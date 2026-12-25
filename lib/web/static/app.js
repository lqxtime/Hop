"use strict";

(function () {
  const state = {
    servers: [],
    trust: new Map(),
    logs: [],
    selectedLogId: "",
    filesServer: "",
    filesPath: "",
    filesLoaded: false,
    currentView: "servers",
  };

  function $(id) {
    return document.getElementById(id);
  }

  function el(tag, className, text) {
    const node = document.createElement(tag);
    if (className) node.className = className;
    if (text !== undefined && text !== null) node.textContent = String(text);
    return node;
  }

  function showError(id, message) {
    const node = $(id);
    if (!message) {
      node.hidden = true;
      node.textContent = "";
      return;
    }
    node.hidden = false;
    node.textContent = message;
  }

  function showNotice(id, message) {
    const node = $(id);
    if (!message) {
      node.hidden = true;
      node.textContent = "";
      return;
    }
    node.hidden = false;
    node.textContent = message;
  }

  let toastTimer = null;
  function toast(message, isError) {
    const node = $("toast");
    node.textContent = message;
    node.className = "toast" + (isError ? " error" : "");
    node.hidden = false;
    if (toastTimer) clearTimeout(toastTimer);
    toastTimer = setTimeout(function () {
      node.hidden = true;
    }, isError ? 5000 : 2400);
  }

  async function api(path, options) {
    const response = await fetch(path, Object.assign({ credentials: "same-origin" }, options || {}));
    let data = null;
    try {
      data = await response.json();
    } catch (err) {
      if (!response.ok) throw new Error("Request failed (" + response.status + ")");
      throw new Error("Server returned an invalid response");
    }
    if (!response.ok) {
      throw new Error((data && data.error) || "Request failed (" + response.status + ")");
    }
    return data;
  }

  function formatDuration(seconds) {
    if (seconds === null || seconds === undefined) return "-";
    if (seconds < 60) return seconds + "s";
    if (seconds < 3600) return Math.floor(seconds / 60) + "m " + (seconds % 60) + "s";
    return Math.floor(seconds / 3600) + "h " + Math.floor((seconds % 3600) / 60) + "m";
  }

  function formatBytes(bytes) {
    if (bytes === 0) return "0 B";
    const units = ["B", "KB", "MB", "GB", "TB"];
    const index = Math.min(Math.floor(Math.log(bytes) / Math.log(1024)), units.length - 1);
    const value = bytes / Math.pow(1024, index);
    return (index === 0 ? value : value.toFixed(1)) + " " + units[index];
  }

  function healthClass(level) {
    if (level === "ok" || level === "healthy") return "ok";
    if (level === "warn" || level === "warning") return "incomplete";
    if (level === "crit" || level === "critical" || level === "fail") return "failed";
    return "unknown";
  }

  function statusClass(info) {
    if (!info) return "missing";
    return info.status === "trusted" ? "trusted" : "missing";
  }

  function statusLabel(info) {
    if (!info) return "not checked";
    return info.status === "trusted" ? "trusted" : "not trusted";
  }

  function targetText(server) {
    let target = (server.user || "") + "@" + (server.host || "");
    if (String(server.port) !== "22") target += ":" + server.port;
    return target;
  }

  function showView(view) {
    state.currentView = view;
    document.querySelectorAll(".view").forEach(function (section) {
      section.hidden = section.id !== "view-" + view;
    });
    document.querySelectorAll(".nav-btn").forEach(function (button) {
      button.classList.toggle("active", button.dataset.view === view);
    });
    if (view === "servers") loadServers();
    if (view === "logs") loadLogs();
    if (view === "files") ensureFiles();
    if (view === "trust") loadTrustView();
  }

  async function loadServers() {
    showError("servers-error", "");
    try {
      const results = await Promise.all([
        api("/api/servers"),
        api("/api/trust").catch(function (err) {
          showError("servers-error", "Host-key status unavailable: " + err.message);
          return [];
        }),
      ]);
      state.servers = results[0];
      state.trust = new Map();
      results[1].forEach(function (item) {
        state.trust.set(item.name, item);
      });
      renderServers();
      renderServerSelect();
    } catch (err) {
      showError("servers-error", err.message);
    }
  }

  function renderServers() {
    const body = $("servers-body");
    body.textContent = "";
    $("servers-empty").hidden = state.servers.length !== 0;
    $("servers-table-wrap").hidden = state.servers.length === 0;
    state.servers.forEach(function (server) {
      const row = el("tr");
      row.appendChild(el("td", "name-cell", server.name));

      const targetCell = el("td", "mono");
      targetCell.appendChild(el("span", "", targetText(server)));
      if (server.comment) targetCell.appendChild(el("div", "muted", server.comment));
      row.appendChild(targetCell);

      row.appendChild(el("td", "", server.auth || "-"));

      const trustCell = el("td");
      const trust = state.trust.get(server.name);
      trustCell.appendChild(el("span", "badge " + statusClass(trust), statusLabel(trust)));
      row.appendChild(trustCell);

      const healthCell = el("td");
      const level = server.status || "unknown";
      const label = level === "unknown" ? "not probed" : level;
      healthCell.appendChild(el("span", "badge " + healthClass(level), label));
      if (server.health !== null && server.health !== undefined) {
        healthCell.appendChild(el("span", "muted", " · " + server.health));
      }
      row.appendChild(healthCell);

      const org = [server.group, server.tags].filter(Boolean).join(" / ");
      row.appendChild(el("td", "muted", org || "-"));
      body.appendChild(row);
    });
  }

  function renderServerSelect() {
    const select = $("files-server");
    const previous = state.filesServer || select.value;
    select.textContent = "";
    if (state.servers.length === 0) {
      select.appendChild(el("option", "", "No servers"));
      select.disabled = true;
      return;
    }
    select.disabled = false;
    state.servers.forEach(function (server) {
      const option = el("option", "", server.name + " · " + targetText(server));
      option.value = server.name;
      select.appendChild(option);
    });
    const names = state.servers.map(function (server) { return server.name; });
    if (previous && names.indexOf(previous) !== -1) {
      select.value = previous;
    } else {
      state.filesServer = names[0];
      select.value = names[0];
    }
  }

  async function loadLogs() {
    showError("logs-error", "");
    try {
      state.logs = await api("/api/logs?limit=100");
      renderLogList();
    } catch (err) {
      showError("logs-error", err.message);
    }
  }

  function renderLogList() {
    const container = $("logs-list");
    container.textContent = "";
    const query = $("log-filter").value.trim().toLowerCase();
    const visible = state.logs.filter(function (log) {
      if (!query) return true;
      return (log.name + " " + log.target + " " + log.id).toLowerCase().indexOf(query) !== -1;
    });
    if (visible.length === 0) {
      container.appendChild(el("p", "empty", state.logs.length === 0 ? "No session logs yet." : "No logs match this filter."));
      return;
    }
    visible.forEach(function (log) {
      let css = "incomplete";
      if (log.complete) css = log.exit_code === 0 ? "ok" : "failed";
      const row = el("button", "log-row");
      row.type = "button";
      row.dataset.id = log.id;
      if (log.id === state.selectedLogId) row.classList.add("selected");
      row.appendChild(el("span", "log-row-status " + css));
      const main = el("span", "log-row-main");
      main.appendChild(el("span", "log-row-name", log.name));
      const meta = el("span", "log-row-meta", log.started_local + " · " + log.target);
      main.appendChild(meta);
      row.appendChild(main);
      row.addEventListener("click", function () {
        selectLog(log.id);
      });
      container.appendChild(row);
    });
  }

  async function selectLog(logId) {
    state.selectedLogId = logId;
    renderLogList();
    const redact = $("log-redact").checked ? "1" : "0";
    try {
      const log = await api("/api/log?id=" + encodeURIComponent(logId) + "&redact=" + redact);
      renderLog(log);
    } catch (err) {
      showError("logs-error", err.message);
    }
  }

  function renderLog(log) {
    $("log-viewer-empty").hidden = true;
    $("log-viewer-content").hidden = false;
    $("log-title").textContent = log.name;
    $("log-target").textContent = log.target;
    $("log-started").textContent = log.started_local;
    $("log-duration").textContent = formatDuration(log.duration_seconds);
    $("log-id").textContent = log.id;
    $("log-terminal").textContent = log.terminal || "(terminal transcript is empty)";
    $("log-redact-note").hidden = !log.redacted;
    const badge = $("log-badge");
    if (!log.complete) {
      badge.textContent = "incomplete";
      badge.className = "badge incomplete";
    } else if (log.exit_code === 0) {
      badge.textContent = "exit 0";
      badge.className = "badge ok";
    } else {
      badge.textContent = "exit " + log.exit_code;
      badge.className = "badge failed";
    }
  }

  async function ensureFiles() {
    if (state.servers.length === 0) {
      try {
        state.servers = await api("/api/servers");
      } catch (err) {
        showError("files-error", err.message);
        return;
      }
      renderServerSelect();
    }
    if (state.servers.length === 0) return;
    if (!state.filesLoaded) {
      state.filesServer = $("files-server").value || (state.servers[0] && state.servers[0].name);
      await loadFiles(state.filesServer, state.filesPath);
    }
  }

  async function loadFiles(server, path) {
    showError("files-error", "");
    showNotice("files-notice", "");
    if (!server) return;
    state.filesServer = server;
    state.filesPath = path;
    state.filesLoaded = true;
    $("files-path").value = path;
    $("files-idle").hidden = true;
    $("files-empty").hidden = true;
    const body = $("files-body");
    body.textContent = "";
    try {
      const data = await api("/api/sftp/list?server=" + encodeURIComponent(server) + "&path=" + encodeURIComponent(path));
      renderFiles(server, data.path, data.entries);
    } catch (err) {
      showError("files-error", err.message);
      $("files-idle").hidden = false;
    }
  }

  function joinRemote(directory, name) {
    if (!directory) return name;
    if (directory.endsWith("/")) return directory + name;
    return directory + "/" + name;
  }

  function parentRemote(path) {
    if (!path || path === "/") return path === "/" ? "/" : "";
    const trimmed = path.replace(/\/+$/, "");
    const index = trimmed.lastIndexOf("/");
    if (index < 0) return "";
    if (index === 0) return "/";
    return trimmed.slice(0, index);
  }

  function renderFiles(server, path, entries) {
    $("files-empty").hidden = entries.length !== 0;
    $("files-idle").hidden = true;
    const body = $("files-body");
    body.textContent = "";
    entries.forEach(function (entry) {
      const row = el("tr");
      const nameCell = el("td");
      const isDir = entry.kind === "dir";
      if (isDir) {
        const button = el("button", "file-name dir", entry.name);
        button.type = "button";
        button.title = "Open directory";
        button.addEventListener("click", function () {
          loadFiles(server, joinRemote(path, entry.name));
        });
        nameCell.appendChild(button);
      } else {
        nameCell.appendChild(el("span", "file-name", entry.name));
      }
      row.appendChild(nameCell);
      row.appendChild(el("td", "muted", entry.kind));
      row.appendChild(el("td", "mono", isDir ? "-" : formatBytes(entry.size)));
      row.appendChild(el("td", "muted", entry.modified || "-"));
      const actionCell = el("td", "actions");
      if (isDir) {
        const open = el("button", "link-btn", "Open");
        open.type = "button";
        open.addEventListener("click", function () {
          loadFiles(server, joinRemote(path, entry.name));
        });
        actionCell.appendChild(open);
      } else {
        const link = el("a", "link-btn", "Download");
        link.href = "/api/sftp/download?server=" + encodeURIComponent(server) +
          "&path=" + encodeURIComponent(joinRemote(path, entry.name));
        actionCell.appendChild(link);
      }
      row.appendChild(actionCell);
      body.appendChild(row);
    });
  }

  async function uploadFile(file) {
    const server = $("files-server").value;
    if (!server) {
      toast("Choose a server before uploading", true);
      return;
    }
    const directory = state.filesPath;
    const remotePath = joinRemote(directory, file.name);
    if (!window.confirm("Upload \"" + file.name + "\" to " + server + ":" + remotePath + "?")) {
      return;
    }
    const query = "server=" + encodeURIComponent(server) +
      "&dir=" + encodeURIComponent(directory) +
      "&name=" + encodeURIComponent(file.name);
    try {
      await api("/api/sftp/upload?" + query, {
        method: "PUT",
        headers: {
          "Content-Type": "application/octet-stream",
          "X-Hop-Request": "1",
        },
        body: file,
      });
      await loadFiles(server, directory);
      showNotice("files-notice", "Uploaded " + file.name + " to " + remotePath);
    } catch (err) {
      showError("files-error", err.message);
    }
  }

  async function loadTrustView() {
    showError("trust-error", "");
    try {
      const items = await api("/api/trust");
      renderTrust(items);
    } catch (err) {
      showError("trust-error", err.message);
    }
  }

  function renderTrust(items) {
    const body = $("trust-body");
    body.textContent = "";
    $("trust-empty").hidden = items.length !== 0;
    items.forEach(function (item) {
      const row = el("tr");
      row.appendChild(el("td", "name-cell", item.name));
      row.appendChild(el("td", "mono", item.lookup));
      const statusCell = el("td");
      statusCell.appendChild(el("span", "badge " + (item.status === "trusted" ? "trusted" : "missing"),
        item.status === "trusted" ? "trusted" : "not trusted"));
      row.appendChild(statusCell);
      const fpCell = el("td", "mono muted", (item.fingerprints || []).join("\n") || "-");
      fpCell.style.whiteSpace = "pre-wrap";
      row.appendChild(fpCell);
      body.appendChild(row);
    });
  }

  function bind() {
    document.querySelectorAll(".nav-btn").forEach(function (button) {
      button.addEventListener("click", function () {
        showView(button.dataset.view);
      });
    });
    $("refresh-servers").addEventListener("click", loadServers);
    $("refresh-logs").addEventListener("click", loadLogs);
    $("refresh-trust").addEventListener("click", loadTrustView);
    $("log-filter").addEventListener("input", renderLogList);
    $("log-redact").addEventListener("change", function () {
      if (state.selectedLogId) selectLog(state.selectedLogId);
    });
    $("files-server").addEventListener("change", function () {
      state.filesLoaded = false;
      state.filesPath = "";
      loadFiles($("files-server").value, "");
    });
    $("files-go").addEventListener("click", function () {
      const server = $("files-server").value;
      if (!server) return;
      loadFiles(server, $("files-path").value.trim());
    });
    $("files-path").addEventListener("keydown", function (event) {
      if (event.key === "Enter") {
        event.preventDefault();
        $("files-go").click();
      }
    });
    $("files-up").addEventListener("click", function () {
      const server = $("files-server").value;
      if (!server) return;
      loadFiles(server, parentRemote(state.filesPath));
    });
    $("files-refresh").addEventListener("click", function () {
      const server = $("files-server").value;
      if (server) loadFiles(server, state.filesPath);
    });
    $("files-upload").addEventListener("change", function (event) {
      const file = event.target.files && event.target.files[0];
      if (file) uploadFile(file);
      event.target.value = "";
    });
  }

  document.addEventListener("DOMContentLoaded", function () {
    bind();
    showView("servers");
  });
})();
