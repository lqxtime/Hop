#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Parse OpenSSH client config files into hop import records."""

from __future__ import annotations

import fnmatch
import getpass
import glob
import os
import re
import shlex
import sys
from dataclasses import dataclass, field
from pathlib import Path
from typing import Iterable, List, Optional, Tuple

SEP = "\x1f"
MULTI_VALUE_KEYS = {
    "certificatefile",
    "dynamicforward",
    "identityfile",
    "localforward",
    "remoteforward",
    "sendenv",
    "setenv",
}
VALID_NAME = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
VALID_OPTION_KEY = re.compile(r"^[A-Za-z][A-Za-z0-9]*$")
VALID_FORWARD = re.compile(r"^[A-Za-z0-9/.][A-Za-z0-9._:/\[\]-]*$")
VALID_DYNAMIC_FORWARD = re.compile(r"^([A-Za-z0-9._\[\]-]+:)?[0-9]+$")
SPECIAL_COMMENTS = {
    "# hop-comment: ": "hop-comment",
    "# hop-group: ": "hop-group",
    "# hop-tags: ": "hop-tags",
}


@dataclass
class Directive:
    """One parsed OpenSSH config directive."""

    key: str
    raw_key: str
    args: List[str]

    @property
    def value(self) -> str:
        """Return the directive value as a single space-joined string."""
        return " ".join(self.args)


@dataclass
class HostBlock:
    """A Host (or global) block with its patterns and directives."""

    patterns: List[str]
    directives: List[Directive] = field(default_factory=list)

    def matches(self, alias: str) -> bool:
        """Return True when alias matches OpenSSH Host pattern rules."""
        negative = [p[1:] for p in self.patterns if p.startswith("!")]
        positive = [p for p in self.patterns if not p.startswith("!")]
        if not positive:
            return False
        lowered = alias.lower()
        for pattern in negative:
            if fnmatch.fnmatchcase(lowered, pattern.lower()):
                return False
        return any(fnmatch.fnmatchcase(lowered, pattern.lower()) for pattern in positive)


def split_directive(raw: str) -> Optional[Directive]:
    """Parse one config line into a Directive; return None for comments."""
    text = raw.strip()
    if not text or text.startswith("#"):
        return None
    tokens = shlex.split(text, comments=False, posix=True)
    if not tokens:
        return None
    if "=" in tokens[0] and not tokens[0].startswith("="):
        key_part, value_part = tokens[0].split("=", 1)
        tokens = [key_part] + ([value_part] if value_part else []) + tokens[1:]
    elif len(tokens) >= 2 and tokens[1] == "=":
        tokens = [tokens[0]] + tokens[2:]
    return Directive(key=tokens[0].lower(), raw_key=tokens[0], args=tokens[1:])


def iter_directives(
    path: Path,
    warnings: List[str],
    stack: Tuple[Path, ...] = (),
) -> Iterable[Tuple[Directive, str]]:
    """Yield directives from path, expanding Include files in place."""
    resolved = path.resolve()
    if resolved in stack:
        warnings.append(f"Include cycle skipped: {path}")
        return
    try:
        text = resolved.read_text(encoding="utf-8", errors="replace")
    except OSError as exc:
        raise OSError(f"Cannot read config file {path}: {exc}") from exc

    for line_no, raw in enumerate(text.splitlines(), 1):
        location = f"{path}:{line_no}"
        stripped = raw.strip()
        if not stripped:
            continue
        if stripped.startswith("#"):
            for prefix, key in SPECIAL_COMMENTS.items():
                if stripped.startswith(prefix):
                    value = stripped[len(prefix) :]
                    yield Directive(key=key, raw_key=key, args=[value]), location
                    break
            continue
        try:
            directive = split_directive(raw)
        except ValueError as exc:
            warnings.append(f"{location}: skipped unparsable line ({exc})")
            continue
        if directive is None:
            continue
        if directive.key == "include":
            if not directive.args:
                warnings.append(f"{location}: Include without a path skipped")
                continue
            for pattern in directive.args:
                expanded = os.path.expanduser(pattern)
                if not os.path.isabs(expanded):
                    expanded = str(resolved.parent / expanded)
                matches = sorted(match for match in glob.glob(expanded) if os.path.isfile(match))
                if not matches:
                    warnings.append(f"{location}: Include matched no files: {pattern}")
                for match in matches:
                    yield from iter_directives(Path(match), warnings, stack + (resolved,))
            continue
        yield directive, location


def parse_config(path: Path) -> Tuple[List[str], List[HostBlock], List[str]]:
    """Build host blocks and concrete alias names from a config file."""
    warnings: List[str] = []
    global_block = HostBlock(patterns=["*"])
    blocks: List[HostBlock] = [global_block]
    current: Optional[HostBlock] = global_block

    for directive, location in iter_directives(path, warnings):
        if directive.key == "match":
            warnings.append(f"{location}: Match block skipped")
            current = None
            continue
        if directive.key == "host":
            if not directive.args:
                warnings.append(f"{location}: Host without patterns skipped")
                current = None
                continue
            block = HostBlock(patterns=directive.args)
            blocks.append(block)
            current = block
            continue
        if current is None:
            continue
        current.directives.append(directive)

    aliases: List[str] = []
    seen = set()
    for block in blocks[1:]:
        for pattern in block.patterns:
            if pattern.startswith("!"):
                continue
            if any(char in pattern for char in "*?[]"):
                continue
            if pattern not in seen:
                aliases.append(pattern)
                seen.add(pattern)
    return aliases, blocks, warnings


def effective_directives(blocks: List[HostBlock], alias: str) -> List[Directive]:
    """Return directives that apply to alias using first-value semantics."""
    result: List[Directive] = []
    seen_single = set()
    for block in blocks:
        if not block.matches(alias):
            continue
        for directive in block.directives:
            if directive.key in MULTI_VALUE_KEYS or directive.key not in seen_single:
                result.append(directive)
                if directive.key not in MULTI_VALUE_KEYS:
                    seen_single.add(directive.key)
    return result


def add_option(
    options: List[str],
    warnings: List[str],
    alias: str,
    key: str,
    value: str,
) -> None:
    """Append a preserved -o option when it can be represented safely."""
    if not VALID_OPTION_KEY.match(key) or not value:
        warnings.append(f"Host {alias}: skipped unsupported option {key}")
        return
    if any(char in value for char in "\r\n\t{};\\"):
        warnings.append(f"Host {alias}: skipped unrepresentable option {key}")
        return
    options.append(f"{key}={value}")


def forward_spec(directive: Directive) -> str:
    """Join OpenSSH forward arguments into one -L/-R/-D specification."""
    if len(directive.args) == 2:
        return f"{directive.args[0]}:{directive.args[1]}"
    return directive.value


def build_profile(
    alias: str,
    directives: List[Directive],
    warnings: List[str],
) -> Optional[List[str]]:
    """Build one Profile record and its forward/option rows for alias."""
    if not VALID_NAME.match(alias):
        warnings.append(f"Skipped Host {alias}: invalid hop profile name")
        return None

    fields: dict[str, str] = {
        "user": os.environ.get("USER") or getpass.getuser(),
        "host": alias,
        "port": "22",
        "proxy_jump": "",
        "connect_timeout": "",
        "keepalive": "",
        "compression": "off",
        "agent_forward": "off",
        "group": "",
        "tags": "",
        "comment": "",
    }
    identity_files: List[str] = []
    certificate_files: List[str] = []
    forwards = {"local": [], "remote": [], "dynamic": []}
    options: List[str] = []
    seen_hostname = False
    seen_user = False
    seen_port = False

    for directive in directives:
        key = directive.key
        value = directive.value
        if key == "hostname" and not seen_hostname:
            fields["host"] = value
            seen_hostname = True
        elif key == "user" and not seen_user:
            fields["user"] = value
            seen_user = True
        elif key == "port" and not seen_port:
            fields["port"] = value
            seen_port = True
        elif key == "identityfile":
            if value:
                identity_files.append(value)
        elif key == "certificatefile":
            if value:
                certificate_files.append(value)
        elif key == "proxyjump" and not fields["proxy_jump"]:
            fields["proxy_jump"] = value
        elif key == "connecttimeout":
            if value.isdigit() and 1 <= int(value) <= 3600:
                fields["connect_timeout"] = value
            elif value:
                add_option(options, warnings, alias, "ConnectTimeout", value)
        elif key == "serveraliveinterval":
            if value.isdigit() and 1 <= int(value) <= 86400:
                fields["keepalive"] = value
            elif value:
                add_option(options, warnings, alias, "ServerAliveInterval", value)
        elif key == "compression":
            lowered = value.lower()
            if lowered in ("yes", "no"):
                fields["compression"] = "on" if lowered == "yes" else "off"
            elif value:
                add_option(options, warnings, alias, "Compression", value)
        elif key == "forwardagent":
            lowered = value.lower()
            if lowered in ("yes", "no"):
                fields["agent_forward"] = "on" if lowered == "yes" else "off"
            elif value:
                add_option(options, warnings, alias, "ForwardAgent", value)
        elif key == "localforward":
            spec = forward_spec(directive)
            if VALID_FORWARD.match(spec) and ":" in spec:
                forwards["local"].append(spec)
            elif spec:
                add_option(options, warnings, alias, "LocalForward", spec)
        elif key == "remoteforward":
            spec = forward_spec(directive)
            if VALID_FORWARD.match(spec) and ":" in spec:
                forwards["remote"].append(spec)
            elif spec:
                add_option(options, warnings, alias, "RemoteForward", spec)
        elif key == "dynamicforward":
            spec = forward_spec(directive)
            if VALID_DYNAMIC_FORWARD.match(spec):
                forwards["dynamic"].append(spec)
            elif spec:
                add_option(options, warnings, alias, "DynamicForward", spec)
        elif key == "hop-comment" and not fields["comment"]:
            fields["comment"] = value
        elif key == "hop-group" and not fields["group"]:
            fields["group"] = value
        elif key == "hop-tags" and not fields["tags"]:
            fields["tags"] = value
        else:
            add_option(options, warnings, alias, directive.raw_key, value)

    for extra in identity_files[1:]:
        add_option(options, warnings, alias, "IdentityFile", extra)
    if identity_files:
        auth = "key"
        identity = identity_files[0]
        certificate = certificate_files[0] if certificate_files else ""
        for extra in certificate_files[1:]:
            add_option(options, warnings, alias, "CertificateFile", extra)
    else:
        auth = "agent"
        identity = ""
        certificate = ""
        for cert in certificate_files:
            add_option(options, warnings, alias, "CertificateFile", cert)

    row = [
        "PROFILE",
        alias,
        fields["user"],
        fields["host"],
        fields["port"],
        auth,
        identity,
        certificate,
        fields["proxy_jump"],
        fields["connect_timeout"],
        fields["keepalive"],
        fields["compression"],
        fields["agent_forward"],
        fields["group"],
        fields["tags"],
        fields["comment"],
    ]
    for column in row:
        if any(char in column for char in (SEP, "\r", "\n", "\t")):
            warnings.append(f"Skipped Host {alias}: unsupported control character in value")
            return None

    rows = [SEP.join(row)]
    for spec in forwards["local"]:
        rows.append(SEP.join(["FORWARD_LOCAL", alias, spec]))
    for spec in forwards["remote"]:
        rows.append(SEP.join(["FORWARD_REMOTE", alias, spec]))
    for spec in forwards["dynamic"]:
        rows.append(SEP.join(["FORWARD_DYNAMIC", alias, spec]))
    for option in options:
        if any(char in option for char in (SEP, "\r", "\n", "\t")):
            warnings.append(f"Host {alias}: skipped option with control character")
            continue
        rows.append(SEP.join(["OPTION", alias, option]))
    return rows


def parse_command(path: str) -> int:
    """Parse a config file and print SEP-delimited import records."""
    config_path = Path(path)
    try:
        aliases, blocks, warnings = parse_config(config_path)
    except OSError as exc:
        sys.stderr.write(f"{exc}\n")
        return 1

    for warning in warnings:
        print(SEP.join(["WARN", warning]))
    warning_count = len(warnings)
    for alias in aliases:
        rows = build_profile(alias, effective_directives(blocks, alias), warnings)
        if rows is None:
            continue
        for row in rows:
            print(row)
    for warning in warnings[warning_count:]:
        print(SEP.join(["WARN", warning]))
    return 0


def main(argv: List[str]) -> int:
    """Run the internal SSH config parser CLI."""
    if len(argv) != 3 or argv[1] != "parse":
        sys.stderr.write("Usage: ssh_config.py parse <config-file>\n")
        return 1
    return parse_command(argv[2])


if __name__ == "__main__":
    sys.exit(main(sys.argv))
