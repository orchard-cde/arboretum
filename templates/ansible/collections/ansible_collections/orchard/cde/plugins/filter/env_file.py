"""Parse systemd EnvironmentFile-style text into a dict."""

from __future__ import annotations


def env_file_to_dict(text):
    result = {}
    for lineno, raw in enumerate(text.splitlines(), start=1):
        line = raw.strip()
        if not line or line[0] in "#;":
            continue
        key, sep, value = line.partition("=")
        key = key.strip()
        if not sep or not key:
            raise ValueError(f"line {lineno}: expected KEY=VALUE, got {raw!r}")
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
            value = value[1:-1]
        result[key] = value
    return result


class FilterModule:
    def filters(self):
        return {"env_file_to_dict": env_file_to_dict}
