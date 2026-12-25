#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Render a recorded terminal transcript as safe plain text for hop.

Reads the raw terminal output captured by script(1), removes escape sequences
and control characters, applies carriage-return and backspace overprinting,
and optionally wraps lines to a visible width. Usage:

    record_text.py <transcript-file> [width]

A width of 0 disables wrapping. Errors are written to stderr.
"""

import sys
import unicodedata


def char_width(ch):
    """Return terminal cell width for one character."""
    if unicodedata.combining(ch):
        return 0
    if unicodedata.category(ch).startswith("C"):
        return 0
    if unicodedata.east_asian_width(ch) in ("W", "F"):
        return 2
    return 1


def display_width(text):
    """Return the terminal cell width of a plain string."""
    return sum(char_width(ch) for ch in text)


def skip_csi(text, pos):
    """Consume a CSI sequence starting after ESC [, returning (params, final, pos)."""
    length = len(text)
    params = []
    while pos < length and "\x30" <= text[pos] <= "\x3f":
        params.append(text[pos])
        pos += 1
    while pos < length and "\x20" <= text[pos] <= "\x2f":
        pos += 1
    final = ""
    if pos < length and "\x40" <= text[pos] <= "\x7e":
        final = text[pos]
        pos += 1
    return "".join(params), final, pos


def skip_osc(text, pos):
    """Consume an OSC sequence starting after ESC ], stopping at BEL or ST."""
    length = len(text)
    while pos < length:
        if text[pos] == "\x07":
            return pos + 1
        if text[pos] == "\x1b" and pos + 1 < length and text[pos + 1] == "\\":
            return pos + 2
        pos += 1
    return pos


def skip_string_sequence(text, pos):
    """Consume a DCS/SOS/PM/APC sequence starting after ESC P/X/^/_, ending at ST."""
    length = len(text)
    while pos < length:
        if text[pos] == "\x1b" and pos + 1 < length and text[pos + 1] == "\\":
            return pos + 2
        pos += 1
    return pos


def render(raw_text, wrap_width):
    """Convert raw terminal text to a list of readable plain-text lines."""
    lines = []
    cells = []
    col = 0

    def put(ch):
        nonlocal cells, col
        width = char_width(ch)
        if width == 0:
            if not unicodedata.combining(ch):
                return
            if col > 0 and cells:
                index = min(col - 1, len(cells) - 1)
                while index >= 0 and cells[index] is None:
                    index -= 1
                if index >= 0:
                    cells[index] += ch
            return
        end = col + width
        if len(cells) < col:
            cells.extend([" "] * (col - len(cells)))
        if len(cells) < end:
            cells.extend([" "] * (end - len(cells)))
        if width == 1:
            cells[col] = ch
        else:
            cells[col] = ch
            cells[col + 1] = None
        col = end

    def commit_line():
        nonlocal cells, col
        text = "".join(c for c in cells if c is not None).rstrip()
        lines.append(text)
        cells = []
        col = 0

    def erase_in_line(mode):
        nonlocal cells, col
        if mode in ("", "0"):
            if col < len(cells):
                cells = cells[:col]
        elif mode == "1":
            end = min(col + 1, len(cells))
            for index in range(end):
                cells[index] = " "
        elif mode in ("2", "3"):
            cells = []
            col = 0

    def erase_chars(count):
        if count < 1:
            return
        for index in range(col, min(col + count, len(cells))):
            cells[index] = " "

    def delete_chars(count):
        nonlocal cells
        if count < 1 or col >= len(cells):
            return
        del cells[col:col + count]

    def insert_blanks(count):
        nonlocal cells
        if count < 1:
            return
        if col > len(cells):
            cells.extend([" "] * (col - len(cells)))
        cells[col:col] = [" "] * count

    pos = 0
    length = len(raw_text)
    while pos < length:
        ch = raw_text[pos]
        if ch == "\x1b":
            pos += 1
            if pos >= length:
                break
            kind = raw_text[pos]
            pos += 1
            if kind == "[":
                params, final, pos = skip_csi(raw_text, pos)
                if final == "K":
                    erase_in_line(params.split(";")[0])
                elif final == "D":
                    count = int(params.split(";")[0]) if params.split(";")[0].isdigit() else 1
                    col = max(0, col - count)
                elif final == "C":
                    count = int(params.split(";")[0]) if params.split(";")[0].isdigit() else 1
                    col += count
                elif final == "G":
                    value = params.split(";")[0]
                    col = max(0, int(value) - 1) if value.isdigit() else 0
                elif final == "X":
                    value = params.split(";")[0]
                    erase_chars(int(value) if value.isdigit() else 1)
                elif final == "P":
                    value = params.split(";")[0]
                    delete_chars(int(value) if value.isdigit() else 1)
                elif final == "@":
                    value = params.split(";")[0]
                    insert_blanks(int(value) if value.isdigit() else 1)
            elif kind == "]":
                pos = skip_osc(raw_text, pos)
            elif kind in ("P", "X", "^", "_"):
                pos = skip_string_sequence(raw_text, pos)
            elif kind in ("(", ")", "*", "+", "-", ".", "/"):
                pos += 1
            # Other two-character escapes are discarded.
            continue
        if ch == "\n" or ch == "\x0b" or ch == "\x0c":
            commit_line()
            pos += 1
            continue
        if ch == "\r":
            col = 0
            pos += 1
            continue
        if ch == "\b":
            col = max(0, col - 1)
            pos += 1
            continue
        if ch == "\t":
            col = (col // 8 + 1) * 8
            pos += 1
            continue
        if ch < " " or ch == "\x7f":
            pos += 1
            continue
        put(ch)
        pos += 1

    if cells or col > 0:
        commit_line()

    if wrap_width <= 0:
        return lines
    wrapped = []
    for line in lines:
        if display_width(line) <= wrap_width:
            wrapped.append(line)
            continue
        current = ""
        current_width = 0
        for ch in line:
            width = char_width(ch)
            if width > 0 and current_width + width > wrap_width and current:
                wrapped.append(current)
                current = ""
                current_width = 0
            current += ch
            current_width += width
        wrapped.append(current)
    return wrapped


def main():
    """Read the transcript path and optional width, then print plain text."""
    if len(sys.argv) < 2 or len(sys.argv) > 3:
        sys.stderr.write("Usage: record_text.py <transcript-file> [width]\n")
        return 2
    path = sys.argv[1]
    wrap_width = 0
    if len(sys.argv) == 3:
        try:
            wrap_width = int(sys.argv[2])
        except ValueError:
            sys.stderr.write("record_text.py: width must be an integer\n")
            return 2
        if wrap_width < 0:
            sys.stderr.write("record_text.py: width must be non-negative\n")
            return 2
    try:
        with open(path, "rb") as handle:
            raw = handle.read()
    except OSError as exc:
        sys.stderr.write("record_text.py: cannot read {0}: {1}\n".format(path, exc))
        return 1
    text = raw.decode("utf-8", errors="replace")
    for line in render(text, wrap_width):
        sys.stdout.write(line + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
