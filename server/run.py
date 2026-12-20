from __future__ import annotations

import os
from pathlib import Path

from app import create_app, socketio

app = create_app()

if __name__ == "__main__":
    cfg = app.config["SETTINGS"]
    port = int(os.getenv("PORT", "5000"))

    cert_file = cfg.ssl_cert_file
    key_file = cfg.ssl_key_file
    use_ssl = bool(
        cert_file and key_file and Path(cert_file).is_file() and Path(key_file).is_file()
    )

    run_kwargs: dict[str, object] = {
        "host": "0.0.0.0",
        "port": port,
        "debug": False,
        "allow_unsafe_werkzeug": True,
    }
    if use_ssl:
        run_kwargs["ssl_context"] = (cert_file, key_file)
        print(f"CallSphere HTTPS server starting on https://0.0.0.0:{port}")
    else:
        print(f"CallSphere HTTP server starting on http://0.0.0.0:{port}")

    socketio.run(app, **run_kwargs)
