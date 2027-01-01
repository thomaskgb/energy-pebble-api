#!/usr/bin/env python3
"""
Nobody may tell the API who they are.

main.py takes Remote-User and Remote-Groups as proof of identity. That is only
safe when every Traefik router to the API either sends the request through
Authelia, which sets those headers itself, or removes them first. This reads
the labels in docker-compose.yml and fails when a router does neither.

Run: python tests/test_identity_headers.py   (or through pytest)
"""
import re
from pathlib import Path

import yaml

COMPOSE = Path(__file__).resolve().parent.parent / "docker-compose.yml"
STRIP = "energypebble-strip-identity"
IDENTITY_HEADERS = {"remote-user", "remote-groups", "remote-name", "remote-email"}


def api_labels():
    labels = yaml.safe_load(COMPOSE.read_text())["services"]["api"]["labels"]
    return dict(label.split("=", 1) for label in labels)


def test_every_api_router_sets_or_removes_identity():
    labels = api_labels()
    routers = {m.group(1) for key in labels
               if (m := re.match(r"traefik\.http\.routers\.([^.]+)\.", key))}
    assert routers, "no routers found, did the labels move?"
    for router in sorted(routers):
        chain = labels.get(f"traefik.http.routers.{router}.middlewares", "").split(",")
        assert "authelia@file" in chain or f"{STRIP}@docker" in chain, (
            f"router {router} passes a visitor's own Remote-User to the API: "
            f"add authelia@file or {STRIP}@docker")
        # Removing the headers after Authelia set them would sign everybody out.
        assert not ("authelia@file" in chain and f"{STRIP}@docker" in chain), (
            f"router {router} has both, pick one")


def test_strip_middleware_removes_every_identity_header():
    prefix = f"traefik.http.middlewares.{STRIP}.headers.customrequestheaders."
    removed = {key[len(prefix):].lower() for key, value in api_labels().items()
               if key.startswith(prefix) and value == ""}
    assert removed == IDENTITY_HEADERS


if __name__ == "__main__":
    test_every_api_router_sets_or_removes_identity()
    test_strip_middleware_removes_every_identity_header()
    print("identity headers: 2 passed")
