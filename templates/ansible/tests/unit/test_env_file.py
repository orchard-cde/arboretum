import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "collections"))

from ansible_collections.orchard.cde.plugins.filter.env_file import (  # noqa: E402
    FilterModule,
    env_file_to_dict,
)


def test_parses_simple_pairs():
    assert env_file_to_dict("A=1\nB=two\n") == {"A": "1", "B": "two"}


def test_skips_blank_and_comment_lines():
    text = "\n# comment\n; also comment\n   \nA=1\n"
    assert env_file_to_dict(text) == {"A": "1"}


def test_splits_on_first_equals_only():
    text = "SPRING_DATASOURCE_URL=jdbc:postgresql://h:5432/db?ssl=true&x=y"
    assert env_file_to_dict(text) == {
        "SPRING_DATASOURCE_URL": "jdbc:postgresql://h:5432/db?ssl=true&x=y"
    }


def test_preserves_shell_and_xml_metacharacters():
    value = "p$a ss`w'o\"rd&<x>"
    assert env_file_to_dict(f"SECRET={value}") == {"SECRET": value}


def test_empty_value():
    assert env_file_to_dict("GOOGLE_CLIENT_ID=") == {"GOOGLE_CLIENT_ID": ""}


def test_strips_matching_outer_quotes():
    assert env_file_to_dict('A="x y"\nB=\'z\'') == {"A": "x y", "B": "z"}


def test_rejects_line_without_equals():
    with pytest.raises(ValueError, match="line 2"):
        env_file_to_dict("A=1\nNOT_AN_ASSIGNMENT\n")


def test_fence_template_shape():
    text = (
        "FENCE_PORT=7779\n"
        "GOOGLE_CLIENT_ID=\n"
        "# No Google credentials configured -> activate fence's \"standalone\" Spring\n"
        "SPRING_PROFILES_ACTIVE=standalone\n"
    )
    assert env_file_to_dict(text) == {
        "FENCE_PORT": "7779",
        "GOOGLE_CLIENT_ID": "",
        "SPRING_PROFILES_ACTIVE": "standalone",
    }


def test_registered_as_filter():
    assert FilterModule().filters()["env_file_to_dict"] is env_file_to_dict
