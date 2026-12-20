from __future__ import annotations

from dataclasses import replace
from pathlib import Path

from app import create_app
from app.config import Settings
from tests.conftest import SQLiteTestDB, register_and_login


def test_ice_servers_lan_mode_returns_empty_list(test_settings: Settings, db: SQLiteTestDB) -> None:
    lan_settings = replace(test_settings, ice_mode="lan")
    app = create_app(settings=lan_settings, db_backend=db)
    client = app.test_client()

    register_and_login(client, full_name="LAN User", email="lan@example.com")
    resp = client.get("/api/v1/calls/ice-servers")
    assert resp.status_code == 200
    body = resp.get_json()
    assert body["mode"] == "lan"
    assert body["ice_servers"] == []


def test_static_spa_serving_and_path_traversal_guard(
    test_settings: Settings, db: SQLiteTestDB, tmp_path: Path
) -> None:
    dist_dir = tmp_path / "dist"
    assets_dir = dist_dir / "assets"
    assets_dir.mkdir(parents=True)
    (dist_dir / "index.html").write_text("<html>SPA_INDEX</html>", encoding="utf-8")
    (assets_dir / "app.js").write_text("console.log('ok');", encoding="utf-8")

    spa_settings = replace(test_settings, serve_static_dir=str(dist_dir))
    app = create_app(settings=spa_settings, db_backend=db)
    client = app.test_client()

    root = client.get("/")
    assert root.status_code == 200
    assert b"SPA_INDEX" in root.data
    assert "font-src 'self'" in root.headers.get("Content-Security-Policy", "")
    assert "style-src 'self' 'unsafe-inline'" in root.headers.get("Content-Security-Policy", "")

    # Client-side route falls back to index.html
    deep = client.get("/app")
    assert deep.status_code == 200
    assert b"SPA_INDEX" in deep.data

    # Real asset is served directly
    asset = client.get("/assets/app.js")
    assert asset.status_code == 200
    assert b"console.log('ok');" in asset.data

    # Unknown API route stays 404 JSON instead of returning index.html
    missing_api = client.get("/api/v1/does-not-exist")
    assert missing_api.status_code == 404
    assert missing_api.is_json

    # Path traversal attempt never leaks files outside dist_dir
    traversal = client.get("/../../etc/passwd")
    assert traversal.status_code == 200
    assert b"SPA_INDEX" in traversal.data
