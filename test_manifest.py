#!/usr/bin/env python3
"""Проверка plugin.json и структуры Lua-пакета «Счётчик КБЖУ» под YaJarvis 0.11.8."""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
VALID_CATEGORIES = {
    "assistant", "home", "media", "info", "productivity",
    "dev", "fun", "system", "other",
}
VALID_ICONS = {
    "puzzle", "shield", "cloud", "wifi", "home", "bolt", "music", "radio",
    "mic", "speaker", "voice", "moon", "heart", "search", "tune", "link",
    "list", "refresh", "play", "done",
}
ALLOWED_PROVIDES = {"tools", "commands", "events", "llm", "stt", "local_stt", "tts", "music"}
ALLOWED_LUA_PERMISSIONS = {
    "commands", "tools", "events", "say", "ask", "transcribe",
    "network", "storage", "timers", "plugins", "spectrum", "udp",
    "station_diagnostics", "dialog",
}
VALID_SETTING_TYPES = {"text", "textarea", "password", "bool", "select", "number", "range"}
OFFICIAL_IDS = {
    "chatgpt", "openai", "gemini", "grok", "elevenlabs", "homeassistant",
    "yandexhome", "smartlife", "xiaomi", "vpn", "youtube", "training", "vosk",
    "yandex-music", "telegram", "weather", "currency", "dice",
}
CORE_TOOLS = {
    "smart_home", "play_music", "music_control", "alice_command",
    "recall_conversation", "edit_memory", "switch_profile", "review_current_wake",
    "home_assistant", "xiaomi_home", "smart_life",
}


def fail(msg):
    print(f"FAIL: {msg}", file=sys.stderr)
    raise SystemExit(1)


def valid_id(value):
    return isinstance(value, str) and 2 <= len(value) <= 32 and re.fullmatch(
        r"[a-z0-9][a-z0-9-]*", value
    ) is not None


def main():
    manifest = json.loads((ROOT / "plugin.json").read_text(encoding="utf-8"))
    main_name = manifest.get("main")
    main_lua = ROOT / main_name if isinstance(main_name, str) else None
    if not main_lua or not main_lua.is_file():
        fail(f"нет файла {main_name!r}")
    if main_lua.stat().st_size > 512 * 1024:
        fail("main.lua больше 512 КБ")

    pid = manifest.get("id")
    if not valid_id(pid) or pid in OFFICIAL_IDS:
        fail(f"некорректный или зарезервированный id {pid!r}")
    for field in ("name", "version", "description", "author"):
        if not str(manifest.get(field, "")).strip():
            fail(f"пустое поле {field}")
    if not re.fullmatch(r"[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})", str(manifest.get("author", ""))):
        fail(f"author должен быть GitHub-логином: {manifest.get('author')!r}")
    if not re.fullmatch(r"\d+\.\d+\.\d+", str(manifest.get("version", ""))):
        fail("version должен быть SemVer")
    if manifest.get("kind") != "lua" or manifest.get("main") != "main.lua":
        fail("ожидается kind=lua и main=main.lua")
    if manifest.get("api") != 1:
        fail("для Lua ожидается api=1")
    if manifest.get("category") not in VALID_CATEGORIES:
        fail(f"некорректная category {manifest.get('category')!r}")
    if manifest.get("icon") not in VALID_ICONS:
        fail(f"некорректная icon {manifest.get('icon')!r}")
    min_core = manifest.get("min_core", "")
    if not re.fullmatch(r"\d+\.\d+\.\d+", min_core) or tuple(
        map(int, min_core.split("."))
    ) > (0, 11, 8):
        fail(f"min_core {min_core!r} должен быть не новее 0.11.8")

    provides = manifest.get("provides", [])
    if provides != ["commands", "tools"]:
        fail(f"provides должен быть ['commands', 'tools']: {provides!r}")
    if not set(provides) <= ALLOWED_PROVIDES:
        fail(f"неизвестные provides: {provides!r}")
    permissions = manifest.get("permissions", [])
    expected_permissions = {"commands", "tools", "storage"}
    if set(permissions) != expected_permissions or len(permissions) != len(expected_permissions):
        fail(f"permissions должны быть ровно {sorted(expected_permissions)}: {permissions!r}")
    extra = set(permissions) - ALLOWED_LUA_PERMISSIONS
    if extra:
        fail(f"неизвестные permissions: {sorted(extra)}")
    if "network" in permissions or manifest.get("network_allow"):
        fail("плагин локальный: network и network_allow не должны использоваться")
    if "entry" in manifest:
        fail("устаревшее поле entry: нужно main")

    settings = manifest.get("settings", [])
    if not isinstance(settings, list):
        fail("settings должен быть массивом объектов, а не объектом")
    seen_keys = set()
    for s in settings:
        if not isinstance(s, dict):
            fail("элемент settings должен быть объектом")
        key = s.get("key", "")
        if not re.fullmatch(r"[A-Za-z0-9_.-]{1,64}", key) or key in seen_keys:
            fail(f"некорректный или повторный ключ settings: {key!r}")
        seen_keys.add(key)
        if not str(s.get("label", "")).strip():
            fail(f"settings.{key}: пустой label")
        kind = s.get("type", "")
        if kind not in VALID_SETTING_TYPES:
            fail(f"settings.{key}: неизвестный тип {kind!r}")
        if "description" in s:
            fail(f"settings.{key}: поле description не из схемы, есть label/hint")
        if kind == "number":
            lo, hi = s.get("min"), s.get("max")
            if lo is not None and hi is not None and hi <= lo:
                fail(f"settings.{key}: max должен быть больше min")
            default = s.get("default")
            if not isinstance(default, (int, float)):
                fail(f"settings.{key}: default для number должен быть числом")
            if lo is not None and default < lo:
                fail(f"settings.{key}: default меньше min")
            if hi is not None and default > hi:
                fail(f"settings.{key}: default больше max")
    if "daily_kcal_limit" not in seen_keys:
        fail("нет настройки daily_kcal_limit")

    actions = manifest.get("actions", [])
    if not actions or len(actions) > 16:
        fail("actions должно быть от 1 до 16")
    seen_actions = set()
    for action in actions:
        aid = action.get("id", "")
        if not valid_id(aid) or aid in seen_actions:
            fail(f"некорректный или повторный action id {aid!r}")
        seen_actions.add(aid)
        label = str(action.get("label", "")).strip()
        if not label or len(label) > 120:
            fail(f"некорректный label действия {aid!r}")
    if not {"summary", "reset"} <= seen_actions:
        fail(f"нужны действия summary/reset: {sorted(seen_actions)}")

    lua = main_lua.read_text(encoding="utf-8")
    for needle in (
        "jarvis.store.get", "jarvis.store.set", "jarvis.now", "jarvis.norm",
        "tools =", "handler = function", "command = function", "panel_action",
        "kbju_add", "kbju_summary", "kbju_reset",
    ):
        if needle not in lua:
            fail(f"в main.lua нет {needle}")
    for forbidden in (
        "os.", "io.", "require(", "string.lower", "jarvis.fetch",
        "jarvis.http", "jarvis.say", "on_command", "os.date", "os.time",
    ):
        if forbidden in lua:
            fail(f"в main.lua не должно быть {forbidden}")
    for tool_name in re.findall(r'name\s*=\s*"([^"]+)"', lua):
        if tool_name in CORE_TOOLS:
            fail(f"инструмент {tool_name!r} конфликтует с CORE_TOOLS")
    if "network_allow" in lua:
        fail("в main.lua не должно быть сетевой логики")

    print("MANIFEST TESTS PASSED")
    print(f"id={pid} version={manifest['version']} min_core={min_core} permissions={permissions}")
    print(f"provides={provides} actions={sorted(seen_actions)}")


if __name__ == "__main__":
    main()
