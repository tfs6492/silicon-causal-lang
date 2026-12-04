"""Paths and config loading."""
from __future__ import annotations

import os
from functools import lru_cache
from pathlib import Path

import yaml
from dotenv import load_dotenv

ROOT = Path(__file__).resolve().parents[2]
CONFIG = ROOT / "config"
DATA = ROOT / "data"
RAW = DATA / "raw"          # append-only API logs (gitignored)
STATE = DATA / "state"      # SQLite run state (gitignored)
CLEAN = DATA / "clean"      # analysis-ready tables
MANIFESTS = DATA / "manifests"

load_dotenv(ROOT / ".env")


@lru_cache
def vignettes() -> dict:
    return yaml.safe_load((CONFIG / "vignettes.yaml").read_text())


@lru_cache
def models_config() -> dict:
    return yaml.safe_load((CONFIG / "models.yaml").read_text())


def model(key: str) -> dict:
    for m in models_config()["models"]:
        if m["key"] == key:
            return m
    raise KeyError(f"unknown model key {key!r}; see config/models.yaml")


def wave_config(wave: int) -> dict:
    for w in vignettes()["waves"]:
        if w["wave"] == wave:
            return w
    raise KeyError(wave)


def require_key(env_var: str) -> str:
    value = os.environ.get(env_var)
    if not value:
        raise RuntimeError(f"{env_var} is not set; add it to .env")
    return value
