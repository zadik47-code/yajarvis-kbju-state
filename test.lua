-- Локальные тесты счётчика КБЖУ с mock-рантаймом jarvis (без сети).

local cyr_upper = {
  "А","Б","В","Г","Д","Е","Ё","Ж","З","И","Й","К","Л","М","Н","О","П",
  "Р","С","Т","У","Ф","Х","Ц","Ч","Ш","Щ","Ъ","Ы","Ь","Э","Ю","Я",
}
local cyr_lower = {
  "а","б","в","г","д","е","ё","ж","з","и","й","к","л","м","н","о","п",
  "р","с","т","у","ф","х","ц","ч","ш","щ","ъ","ы","ь","э","ю","я",
}

local function lower_cyr(s)
  for i = 1, #cyr_upper do
    s = s:gsub(cyr_upper[i], cyr_lower[i])
  end
  return s
end

local function mock_norm(s)
  s = lower_cyr(tostring(s or ""))
  s = s:gsub("ё", "е")
  s = s:gsub("[%p%c]", " ")
  s = s:gsub("%s+", " ")
  s = s:gsub("^%s+", ""):gsub("%s+$", "")
  return s
end

local store_data = {}
local fail_store_get = false
local fail_store_set = false
local now_value = 1798488000000
local last_status = ""

local function clone_state(v)
  if type(v) ~= "table" then return v end
  return { day = v.day, kcal = v.kcal, p = v.p, f = v.f, c = v.c }
end

jarvis = {
  settings = { daily_kcal_limit = 1500 },
  info = { timezone = "Europe/Moscow" },
  now = function() return now_value end,
  norm = mock_norm,
  normalize = function(s)
    local t = mock_norm(s)
    for _, wake in ipairs({ "джарвис", "jarvis", "алиса" }) do
      if t:sub(1, #wake + 1) == wake .. " " then
        t = t:sub(#wake + 2)
        break
      end
    end
    return t
  end,
  status = function(s) last_status = tostring(s or "") end,
  store = {
    get = function(key)
      if fail_store_get then error("store read failed", 0) end
      return clone_state(store_data[key])
    end,
    set = function(key, value)
      if fail_store_set then error("store write failed", 0) end
      store_data[key] = clone_state(value)
    end,
  },
}

local plugin

local function reset_env(opts)
  opts = opts or {}
  store_data = {}
  fail_store_get = false
  fail_store_set = false
  now_value = opts.now or 1798488000000 -- 2026-12-28 20:00 UTC = 23:00 МСК
  last_status = ""
  jarvis.settings = { daily_kcal_limit = opts.limit or 1500 }
  jarvis.info = { timezone = opts.timezone or "Europe/Moscow" }
  plugin = dofile("main.lua")
end

local function assert_eq(actual, expected, label)
  if actual ~= expected then
    error(label .. ": ожидалось «" .. tostring(expected) .. "», получено «" .. tostring(actual) .. "»")
  end
end

local function contains(haystack, needle, label)
  if type(haystack) ~= "string" or not haystack:find(needle, 1, true) then
    error(label .. ": нет «" .. needle .. "» в «" .. tostring(haystack) .. "»")
  end
end

local function tool(name)
  for _, t in ipairs(plugin.tools or {}) do
    if t.name == name then return t end
  end
  error("нет инструмента " .. name)
end

local function call_tool(name, args)
  return tool(name).handler(args)
end

-- 1. init/configure и пустая сводка
reset_env()
plugin.init()
contains(last_status, "0 из 1500", "init status")
local empty = call_tool("kbju_summary", {})
assert_eq(empty.ok, true, "summary ok")
assert_eq(empty.day, "2026-12-28", "summary day")
assert_eq(empty.kcal, 0, "summary kcal")
assert_eq(empty.left_kcal, 1500, "summary left")
contains(empty.text, "За сегодня 0 килокалорий", "пустая сводка")
contains(empty.text, "Осталось 1500 килокалорий до лимита 1500", "пустой остаток")

jarvis.settings.daily_kcal_limit = 1800
plugin.configure({ daily_kcal_limit = 1800 })
contains(last_status, "0 из 1800", "configure новым лимитом")
local configured = call_tool("kbju_summary", {})
assert_eq(configured.limit_kcal, 1800, "новый лимит в сводке")
jarvis.settings.daily_kcal_limit = 1800
plugin.configure({ daily_kcal_limit = -5 })
assert_eq(call_tool("kbju_summary", {}).limit_kcal, 1800, "некорректный лимит не применяется")
print("OK init/configure")

-- 2. инструменты add/summary/reset
reset_env()
local added = call_tool("kbju_add", { kcal = 520, p = 31.9, f = 12.2, c = 60.8 })
assert_eq(added.ok, true, "add ok")
assert_eq(added.total_kcal, 520, "add kcal floor")
assert_eq(added.total_p, 31, "add p floor")
assert_eq(added.total_f, 12, "add f floor")
assert_eq(added.total_c, 60, "add c floor")
assert_eq(added.left_kcal, 980, "add left")
contains(added.text, "За сегодня 520 килокалорий", "add text total")
contains(added.text, "Осталось 980 килокалорий", "add text left")
contains(last_status, "520 из 1500", "add status")

local aliases = call_tool("kbju_add", { kcal = 130, protein = 5, fat = 3, carbs = 10 })
assert_eq(aliases.ok, true, "aliases ok")
assert_eq(aliases.total_kcal, 650, "aliases total")
assert_eq(aliases.total_p, 36, "aliases protein")
assert_eq(aliases.total_f, 15, "aliases fat")
assert_eq(aliases.total_c, 70, "aliases carbs")

local summary = call_tool("kbju_summary", {})
assert_eq(summary.kcal, 650, "summary kcal")
assert_eq(summary.p, 36, "summary p")
assert_eq(summary.f, 15, "summary f")
assert_eq(summary.c, 70, "summary c")
assert_eq(summary.left_kcal, 850, "summary left")
contains(summary.text, "Белки 36 граммов", "граммы")
contains(summary.text, "жиры 15 граммов", "жиры")
contains(summary.text, "углеводы 70 граммов", "углеводы")

local over = call_tool("kbju_add", { kcal = 1200 })
assert_eq(over.ok, true, "over ok")
assert_eq(over.left_kcal, -350, "over left")
contains(over.text, "Перебор 350 килокалорий", "перебор")

local reset = call_tool("kbju_reset", {})
assert_eq(reset.ok, true, "reset ok")
contains(reset.text, "сброшен", "reset text")
local after_reset = call_tool("kbju_summary", {})
assert_eq(after_reset.kcal, 0, "после сброса kcal")
assert_eq(after_reset.p, 0, "после сброса p")
print("OK tools add/summary/reset")

-- 3. валидация инструмента add
reset_env()
local before = call_tool("kbju_summary", {})
local bad_cases = {
  { args = "not a table", err = "invalid_args", label = "не таблица" },
  { args = { kcal = "abc" }, err = "invalid_args", label = "не число" },
  { args = { kcal = 100, p = 0 / 0 }, err = "invalid_args", label = "NaN" },
  { args = { kcal = 100, p = math.huge }, err = "invalid_args", label = "бесконечность" },
  { args = { kcal = -100 }, err = "negative_values", label = "отрицательное" },
  { args = { kcal = 100, p = -1 }, err = "negative_values", label = "отрицательный белок" },
  { args = { kcal = 100001 }, err = "too_large", label = "слишком много ккал" },
  { args = { kcal = 100, p = 10001 }, err = "too_large", label = "слишком много белка" },
  { args = { kcal = 0, p = 0, f = 0, c = 0 }, err = "empty_values", label = "нули" },
}
for _, case in ipairs(bad_cases) do
  local result = call_tool("kbju_add", case.args)
  assert_eq(result.ok, false, "ошибка add: " .. case.label)
  assert_eq(result.error, case.err, "код ошибки add: " .. case.label)
  contains(result.text, "КБЖУ", "текст ошибки add: " .. case.label)
end
local after_bad = call_tool("kbju_summary", {})
assert_eq(after_bad.kcal, before.kcal, "ошибки не меняют kcal")
assert_eq(after_bad.p, before.p, "ошибки не меняют p")
print("OK add validation")

-- 4. голосовые команды и пропуск чужих фраз
reset_env()
local foreign = {
  "съел 200 г куриной грудки и огурец",
  "добавь 300 грамм творога",
  "включи свет",
  "сколько времени",
  "отмена",
  "стоп",
  "",
}
for _, phrase in ipairs(foreign) do
  assert_eq(plugin.command(phrase), nil, "чужая фраза: " .. phrase)
end
assert_eq(call_tool("kbju_summary", {}).kcal, 0, "чужие фразы не меняют счётчик")

contains(plugin.command("Джарвис, добавь 350 калорий!"), "За сегодня 350 килокалорий", "добавь 350 калорий")
contains(plugin.command("прибавь 400 ккал"), "За сегодня 750 килокалорий", "прибавь 400 ккал")
assert_eq(call_tool("kbju_summary", {}).kcal, 750, "ручное добавление")

for _, phrase in ipairs({
  "сколько я сегодня наел",
  "сколько я сегодня съел",
  "сколько калорий осталось",
  "остаток калорий",
  "сводка кбжу",
  "сводка бжу",
  "кбжу за сегодня",
  "сводка кбжу пожалуйста",
}) do
  local reply = plugin.command(phrase)
  contains(reply, "За сегодня 750 килокалорий", "сводка: " .. phrase)
  contains(reply, "Осталось 750 килокалорий", "остаток: " .. phrase)
end

local bad_add = plugin.command("добавь 0 калорий")
contains(bad_add, "Не удалось добавить калории", "нулевое ручное добавление")

for _, phrase in ipairs({
  "сбрось калории",
  "сбрось кбжу",
  "обнули кбжу",
  "обнули калории",
  "сброс кбжу",
  "сбрось кбжу пожалуйста",
}) do
  call_tool("kbju_add", { kcal = 10 })
  local reply = plugin.command(phrase)
  contains(reply, "сброшен", "сброс: " .. phrase)
  assert_eq(call_tool("kbju_summary", {}).kcal, 0, "после сброса: " .. phrase)
end
print("OK commands/foreign")

-- 5. смена дня по часовому поясу и сохранение между перезагрузками
reset_env({ now = 1798488000000, timezone = "Europe/Moscow" }) -- 28.12.2026 23:00 МСК
call_tool("kbju_add", { kcal = 300, p = 20, f = 10, c = 30 })
assert_eq(call_tool("kbju_summary", {}).day, "2026-12-28", "до полуночи")
-- Перезагрузка плагина в тот же день: данные из store сохраняются.
plugin = dofile("main.lua")
local persisted = call_tool("kbju_summary", {})
assert_eq(persisted.day, "2026-12-28", "после перезагрузки день")
assert_eq(persisted.kcal, 300, "после перезагрузки kcal")
assert_eq(persisted.p, 20, "после перезагрузки p")

-- 22:00 UTC = 01:00 следующего дня по Москве.
now_value = 1798495200000
local new_day = call_tool("kbju_summary", {})
assert_eq(new_day.day, "2026-12-29", "новый день")
assert_eq(new_day.kcal, 0, "новый день обнулил kcal")
assert_eq(new_day.p, 0, "новый день обнулил p")
assert_eq(store_data.state.kcal, 0, "новый день сохранён в store")

-- 21:30 UTC = 00:30 следующего дня по Москве, но ещё 28-е по UTC.
reset_env({ now = 1798493400000, timezone = "Europe/Moscow" })
assert_eq(call_tool("kbju_summary", {}).day, "2026-12-29", "МСК уже следующий день")
jarvis.info.timezone = "Unknown/Zone"
plugin.configure({ daily_kcal_limit = 1500 })
assert_eq(call_tool("kbju_summary", {}).day, "2026-12-28", "неизвестный пояс -> UTC")

-- Числовой пояс UTC+5.
reset_env({ now = 1798488000000, timezone = "UTC+5" })
assert_eq(call_tool("kbju_summary", {}).day, "2026-12-29", "UTC+5 после полуночи")
print("OK day rollover/persistence")

-- 6. сбои store не ломают плагин
reset_env()
fail_store_get = true
fail_store_set = true
plugin.init()
local resilient = call_tool("kbju_add", { kcal = 250 })
assert_eq(resilient.ok, true, "add без store")
contains(plugin.command("сводка кбжу"), "За сегодня 250 килокалорий", "сводка без store")
assert_eq(plugin.command("сбрось кбжу") ~= nil, true, "сброс без store")
print("OK store failure resilience")

-- 7. панель действий
reset_env()
call_tool("kbju_add", { kcal = 100 })
local panel_summary = plugin.panel_action({ action = "summary" })
contains(panel_summary.message, "За сегодня 100 килокалорий", "панель summary")
local panel_reset = plugin.panel_action({ action = "reset" })
contains(panel_reset.message, "сброшен", "панель reset")
contains(plugin.panel_action({ action = "unknown" }).message, "Неизвестное действие", "панель unknown")
contains(plugin.panel_action(nil).message, "Неизвестное действие", "панель nil")
print("OK panel_action")

-- 8. схема инструментов
reset_env()
assert_eq(type(plugin.tools), "table", "tools table")
assert_eq(#plugin.tools, 3, "три инструмента")
for _, t in ipairs(plugin.tools) do
  assert_eq(type(t.name), "string", "имя инструмента")
  assert_eq(type(t.description), "string", "описание инструмента")
  assert_eq(type(t.parameters), "table", "схема инструмента")
  assert_eq(type(t.handler), "function", "обработчик инструмента")
end
assert_eq(tool("kbju_add").parameters.required[1], "kcal", "required kcal")
print("OK tool schema")

print("ALL KBJU TESTS PASSED")
