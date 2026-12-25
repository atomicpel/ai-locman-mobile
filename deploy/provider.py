"""Launch only the mobile Codex service with a Responses API provider."""
import json
import os
import sys
from urllib.parse import urlsplit


def command(env, check=False):
    url = env.get("LOCMAN_PROVIDER_URL", "").strip().rstrip("/")
    model = env.get("LOCMAN_MODEL", "").strip()
    parts = urlsplit(url)
    local = parts.hostname in ("127.0.0.1", "::1")
    if (not parts.hostname or parts.username is not None or parts.query
            or parts.fragment or not model or any(c.isspace() for c in url)
            or not (parts.scheme == "https" or (local and parts.scheme == "http"))):
        raise ValueError("Check LOCMAN_PROVIDER_URL and LOCMAN_MODEL")
    config = {
        "model": model,
        "model_provider": "locman",
        "model_providers.locman.name": "Locman",
        "model_providers.locman.base_url": url,
        "model_providers.locman.wire_api": "responses",
        "model_providers.locman.requires_openai_auth": False,
    }
    if env.get("LOCMAN_PROVIDER_KEY"):
        config["model_providers.locman.env_key"] = "LOCMAN_PROVIDER_KEY"
        config["shell_environment_policy.exclude"] = ["LOCMAN_PROVIDER_KEY"]
    elif not local:
        raise ValueError("Missing LOCMAN_PROVIDER_KEY")
    # Only opt in when this endpoint really is the historical FCC gateway.
    if env.get("LOCMAN_FCC_ALIAS") == "1":
        if not local:
            raise ValueError("FCC alias requires a local FCC endpoint")
        config.update({key.replace("model_providers.locman.", "model_providers.fcc."): value
                       for key, value in config.items()
                       if key.startswith("model_providers.locman.")})
        config["model_providers.fcc.name"] = "FCC"
    args = ["/root/.local/bin/codex", "app-server"]
    for key, value in config.items():
        args.extend(["-c", key + "=" + json.dumps(value)])
    if check:
        return args + ["--strict-config", "--print-startup-config"]
    return args + ["--listen", "ws://127.0.0.1:4577", "--ws-auth", "capability-token",
                   "--ws-token-file", "/root/ai-locman-mobile/run/ws.token"]


if __name__ == "__main__":
    args = command(os.environ, check=sys.argv[1:] == ["--check"])
    os.execv(args[0], args)
