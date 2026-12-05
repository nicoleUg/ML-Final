"""Read the private API token from the environment or the repository .env."""
import os
from pathlib import Path

TOKEN_NAME = "CONCRETO_API_TOKEN"
ENV_FILE = Path(__file__).resolve().parents[1] / ".env"


def api_token():
    return setting(TOKEN_NAME)


def setting(name):
    if name in os.environ:
        return os.environ[name].strip()
    if os.environ.get("RENDER") == "true" or not ENV_FILE.is_file():
        return ""
    for line in ENV_FILE.read_text(encoding="utf-8-sig").splitlines():
        key, separator, value = line.partition("=")
        if separator and key.strip() == name:
            value = value.strip()
            if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
                value = value[1:-1]
            return value
    return ""
