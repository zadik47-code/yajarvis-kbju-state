-- Локальный дневной счётчик КБЖУ для YaJarvis (Lua 5.4, api 1).
-- Без сети, API-ключей и os/io: еду оценивает ИИ-агент, плагин хранит итог за день.

local DEFAULT_KCAL_LIMIT = 1500
local MAX_KCAL_ADD = 100000
local MAX_MACRO_ADD = 10000
local STORE_KEY = "state"

local cfg = {
  daily_kcal_limit = DEFAULT_KCAL_LIMIT,
}

local state = {
  loaded = false,
  day = 0,
  kcal = 0,
  p = 0,
  f = 0,
  c = 0,
}

-- Часовые пояса, для которых день считается по локальному времени.
-- Для остальных используется UTC (в Lua-песочнице нет модуля даты).
local TZ_OFFSET_MINUTES = {
  ["UTC"] = 0, ["Etc/UTC"] = 0, ["GMT"] = 0,
  ["Europe/London"] = 0, ["Europe/Lisbon"] = 0,
  ["Europe/Berlin"] = 60, ["Europe/Paris"] = 60, ["Europe/Warsaw"] = 60,
  ["Europe/Kaliningrad"] = 120, ["Europe/Kyiv"] = 120, ["Europe/Kiev"] = 120,
  ["Europe/Moscow"] = 180, ["Europe/Minsk"] = 180, ["Europe/Istanbul"] = 180,
  ["Europe/Simferopol"] = 180,
  ["Europe/Samara"] = 240, ["Europe/Astrakhan"] = 240, ["Europe/Saratov"] = 240,
  ["Europe/Ulyanovsk"] = 240, ["Asia/Baku"] = 240, ["Asia/Yerevan"] = 240,
  ["Asia/Yekaterinburg"] = 300, ["Asia/Tashkent"] = 300, ["Asia/Almaty"] = 300,
  ["Asia/Omsk"] = 360, ["Asia/Bishkek"] = 360,
  ["Asia/Novosibirsk"] = 420,
  ["Asia/Krasnoyarsk"] = 480, ["Asia/Irkutsk"] = 480,
  ["Asia/Yakutsk"] = 540, ["Asia/Tokyo"] = 540, ["Asia/Seoul"] = 540,
  ["Asia/Vladivostok"] = 600,
  ["Asia/Magadan"] = 660, ["Asia/Sakhalin"] = 660,
  ["Asia/Kamchatka"] = 720, ["Asia/Anadyr"] = 720,
}

local RESET_PHRASES = {
  "сбрось калории",
  "сбрось кбжу",
  "обнули кбжу",
  "обнули калории",
  "сброс кбжу",
  "сбрось дневной счетчик",
}

local SUMMARY_PHRASES = {
  "сколько я сегодня наел",
  "сколько я сегодня съел",
  "сколько калорий осталось",
  "остаток калорий",
  "сводка кбжу",
  "сводка бжу",
  "кбжу за сегодня",
}

local function trim(s)
  return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function normalize(raw)
  local s = tostring(raw or "")
  if type(jarvis) == "table" and type(jarvis.normalize) == "function" then
    return jarvis.normalize(s)
  end
  if type(jarvis) == "table" and type(jarvis.norm) == "function" then
    return jarvis.norm(s)
  end
  return trim(s)
end

local function set_status(text)
  if type(jarvis) == "table" and type(jarvis.status) == "function" then
    pcall(jarvis.status, text)
  end
end

local function settings_table()
  return type(jarvis) == "table" and type(jarvis.settings) == "table" and jarvis.settings or {}
end

local function limit_from(value)
  local n = tonumber(value)
  if not n or n ~= n or n == math.huge or n == -math.huge then return nil end
  if n <= 0 or n > 100000 then return nil end
  return math.floor(n)
end

local function effective_limit()
  local settings = settings_table()
  local from_settings = limit_from(settings.daily_kcal_limit)
  if from_settings then return from_settings end
  return cfg.daily_kcal_limit
end

local function now_ms()
  if type(jarvis) == "table" and type(jarvis.now) == "function" then
    local n = tonumber(jarvis.now())
    if n and n == n then return n end
  end
  return 0
end

local function timezone_offset_minutes()
  local info = type(jarvis) == "table" and jarvis.info or nil
  local tz = info and info.timezone or ""
  if type(tz) ~= "string" then return 0 end
  if TZ_OFFSET_MINUTES[tz] ~= nil then return TZ_OFFSET_MINUTES[tz] end
  local prefix, sign, hh, mm = tz:match("^(UTC)([+-])(%d%d?):(%d%d)$")
  if not prefix then
    prefix, sign, hh, mm = tz:match("^(UTC)([+-])(%d%d?)$")
  end
  if not prefix then
    prefix, sign, hh, mm = tz:match("^(GMT)([+-])(%d%d?):(%d%d)$")
  end
  if not prefix then
    prefix, sign, hh, mm = tz:match("^(GMT)([+-])(%d%d?)$")
  end
  if prefix then
    local minutes = tonumber(hh) * 60 + (tonumber(mm) or 0)
    if minutes <= 14 * 60 then
      return sign == "-" and -minutes or minutes
    end
  end
  return 0
end

local function current_day_number()
  local offset_ms = timezone_offset_minutes() * 60000
  return math.floor((now_ms() + offset_ms) / 86400000)
end

local function date_string(day_number)
  -- Гражданская дата из номера дня Unix (алгоритм Howard Hinnant), без модуля даты.
  local z = math.floor(day_number) + 719468
  local era = math.floor((z >= 0 and z or z - 146096) / 146097)
  local doe = z - era * 146097
  local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524)
    - math.floor(doe / 146096)) / 365)
  local y = yoe + era * 400
  local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
  local mp = math.floor((5 * doy + 2) / 153)
  local d = doy - math.floor((153 * mp + 2) / 5) + 1
  local m = mp + (mp < 10 and 3 or -9)
  if m <= 2 then y = y + 1 end
  return string.format("%04d-%02d-%02d", y, m, d)
end

local function nonneg_int(value)
  local n = tonumber(value)
  if not n or n ~= n or n == math.huge or n == -math.huge or n < 0 then return 0 end
  return math.floor(n)
end

local function load_state()
  if state.loaded then return end
  state.loaded = true
  if type(jarvis) == "table" and type(jarvis.store) == "table"
      and type(jarvis.store.get) == "function" then
    local ok, saved = pcall(jarvis.store.get, STORE_KEY)
    if ok and type(saved) == "table" then
      local day = tonumber(saved.day)
      if day and day == day and day ~= math.huge and day ~= -math.huge then
        state.day = math.floor(day)
      end
      state.kcal = nonneg_int(saved.kcal)
      state.p = nonneg_int(saved.p)
      state.f = nonneg_int(saved.f)
      state.c = nonneg_int(saved.c)
    end
  end
end

local function save_state()
  if type(jarvis) == "table" and type(jarvis.store) == "table"
      and type(jarvis.store.set) == "function" then
    pcall(jarvis.store.set, STORE_KEY, {
      day = state.day,
      kcal = state.kcal,
      p = state.p,
      f = state.f,
      c = state.c,
    })
  end
end

local function sync_day()
  load_state()
  local today = current_day_number()
  if state.day ~= today then
    state.day = today
    state.kcal, state.p, state.f, state.c = 0, 0, 0, 0
    save_state()
  end
end

local function plural(n, one, few, many)
  n = math.abs(math.floor(n))
  local mod10 = n % 10
  local mod100 = n % 100
  if mod10 == 1 and mod100 ~= 11 then return one end
  if mod10 >= 2 and mod10 <= 4 and (mod100 < 12 or mod100 > 14) then return few end
  return many
end

local function kcal_word(n)
  return plural(n, "килокалория", "килокалории", "килокалорий")
end

local function gram_word(n)
  return plural(n, "грамм", "грамма", "граммов")
end

local function summary_text()
  local limit = effective_limit()
  local left = limit - state.kcal
  local base = string.format(
    "За сегодня %d %s. Белки %d %s, жиры %d %s, углеводы %d %s.",
    state.kcal, kcal_word(state.kcal),
    state.p, gram_word(state.p),
    state.f, gram_word(state.f),
    state.c, gram_word(state.c)
  )
  if left >= 0 then
    return base .. string.format(
      " Осталось %d %s до лимита %d.",
      left, kcal_word(left), limit
    )
  end
  return base .. string.format(
    " Перебор %d %s.", -left, kcal_word(-left)
  )
end

local function status_text()
  local limit = effective_limit()
  local left = limit - state.kcal
  if left >= 0 then
    return string.format("КБЖУ: %d из %d ккал, осталось %d", state.kcal, limit, left)
  end
  return string.format("КБЖУ: %d из %d ккал, перебор %d", state.kcal, limit, -left)
end

local function summary_block()
  sync_day()
  local limit = effective_limit()
  local text = summary_text()
  set_status(status_text())
  return {
    ok = true,
    day = date_string(state.day),
    kcal = state.kcal,
    p = state.p,
    f = state.f,
    c = state.c,
    left_kcal = limit - state.kcal,
    limit_kcal = limit,
    text = text,
  }
end

local function reset_state()
  load_state()
  state.day = current_day_number()
  state.kcal, state.p, state.f, state.c = 0, 0, 0, 0
  save_state()
  set_status(status_text())
  return { ok = true, text = "Дневной счётчик КБЖУ сброшен." }
end

local function parse_amount(value)
  if value == nil then return 0 end
  local n = tonumber(value)
  if not n or n ~= n or n == math.huge or n == -math.huge then return nil end
  return n
end

local function add_entry(args)
  sync_day()
  if type(args) ~= "table" then
    return { ok = false, error = "invalid_args", text = "Неверные данные для добавления КБЖУ." }
  end
  local kcal = parse_amount(args.kcal)
  local p = parse_amount(args.p ~= nil and args.p or args.protein)
  local f = parse_amount(args.f ~= nil and args.f or args.fat)
  local c = parse_amount(args.c ~= nil and args.c or args.carbs)
  if not kcal or not p or not f or not c then
    return { ok = false, error = "invalid_args", text = "Неверные данные для добавления КБЖУ." }
  end
  if kcal < 0 or p < 0 or f < 0 or c < 0 then
    return { ok = false, error = "negative_values", text = "КБЖУ не может быть отрицательным." }
  end
  if kcal > MAX_KCAL_ADD or p > MAX_MACRO_ADD or f > MAX_MACRO_ADD or c > MAX_MACRO_ADD then
    return { ok = false, error = "too_large", text = "Слишком большое значение КБЖУ." }
  end
  local ik, ip, iff, ic = math.floor(kcal), math.floor(p), math.floor(f), math.floor(c)
  if ik == 0 and ip == 0 and iff == 0 and ic == 0 then
    return { ok = false, error = "empty_values", text = "Нулевое добавление КБЖУ пропущено." }
  end
  state.kcal = state.kcal + ik
  state.p = state.p + ip
  state.f = state.f + iff
  state.c = state.c + ic
  save_state()
  local limit = effective_limit()
  set_status(status_text())
  return {
    ok = true,
    day = date_string(state.day),
    total_kcal = state.kcal,
    total_p = state.p,
    total_f = state.f,
    total_c = state.c,
    left_kcal = limit - state.kcal,
    limit_kcal = limit,
    text = summary_text(),
  }
end

local function mention_phrase(text, phrase)
  if text == phrase then return true end
  return text:sub(1, #phrase) == phrase and text:sub(#phrase + 1, #phrase + 1) == " "
end

local function matches_any(text, phrases)
  for _, phrase in ipairs(phrases) do
    if mention_phrase(text, phrase) then return true end
  end
  return false
end

local function manual_kcal_from(norm)
  local _, number, unit = norm:match("^(добавь)%s+(%d+)%s+(%S+)")
  if not number then
    _, number, unit = norm:match("^(прибавь)%s+(%d+)%s+(%S+)")
  end
  if not number then return nil end
  local units = {
    ["кал"] = true,
    ["ккал"] = true,
    ["калорий"] = true,
    ["калории"] = true,
    ["калория"] = true,
    ["калорию"] = true,
    ["килокалорий"] = true,
  }
  if not units[unit] then return nil end
  return tonumber(number)
end

local function handle_command(text)
  sync_day()
  local norm = normalize(text)

  if matches_any(norm, RESET_PHRASES) then
    return reset_state().text
  end
  if matches_any(norm, SUMMARY_PHRASES) then
    return summary_block().text
  end

  local kcal_num = manual_kcal_from(norm)
  if kcal_num then
    local result = add_entry({ kcal = kcal_num })
    if result.ok then
      return result.text
    end
    return "Не удалось добавить калории: " .. tostring(result.text)
  end

  -- Остальные фразы (включая описание еды) уходят ИИ-агенту.
  return nil
end

local function tool_add(args)
  return add_entry(args)
end

local function tool_summary()
  return summary_block()
end

local function tool_reset()
  return reset_state()
end

local plugin = {
  init = function()
    sync_day()
    set_status(status_text())
  end,

  configure = function(settings)
    local limit = type(settings) == "table" and limit_from(settings.daily_kcal_limit) or nil
    if limit then
      cfg.daily_kcal_limit = limit
    end
    sync_day()
    set_status(status_text())
  end,

  command = function(text)
    local ok, reply = pcall(handle_command, text)
    if ok then return reply end
    set_status("Ошибка счётчика КБЖУ")
    return "Не удалось обработать команду КБЖУ."
  end,

  panel_action = function(req)
    local action = req and req.action
    if action == "summary" then
      return { message = summary_block().text }
    end
    if action == "reset" then
      return { message = reset_state().text }
    end
    return { message = "Неизвестное действие" }
  end,

  tools = {
    {
      name = "kbju_add",
      description = "Добавляет калории, белки, жиры и углеводы съеденной еды в дневной счётчик КБЖУ и возвращает обновлённую сводку.",
      parameters = {
        type = "object",
        properties = {
          kcal = { type = "number", description = "Калории, килокалорий" },
          p = { type = "number", description = "Белки, граммов" },
          f = { type = "number", description = "Жиры, граммов" },
          c = { type = "number", description = "Углеводы, граммов" },
        },
        required = { "kcal" },
      },
      handler = function(args)
        local ok, result = pcall(tool_add, args)
        if ok then return result end
        return { ok = false, error = "internal_error", text = "Не удалось добавить КБЖУ." }
      end,
    },
    {
      name = "kbju_summary",
      description = "Возвращает сводку КБЖУ за текущий день: калории, белки, жиры, углеводы и остаток до дневного лимита.",
      parameters = {
        type = "object",
        properties = {},
      },
      handler = function()
        local ok, result = pcall(tool_summary)
        if ok then return result end
        return { ok = false, error = "internal_error", text = "Не удалось получить сводку КБЖУ." }
      end,
    },
    {
      name = "kbju_reset",
      description = "Сбрасывает дневной счётчик КБЖУ за сегодняшний день.",
      parameters = {
        type = "object",
        properties = {},
      },
      handler = function()
        local ok, result = pcall(tool_reset)
        if ok then return result end
        return { ok = false, error = "internal_error", text = "Не удалось сбросить счётчик КБЖУ." }
      end,
    },
  },
}

return plugin
