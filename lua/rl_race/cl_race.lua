-- =====================================================================
--  cl_race.lua  -  HUD, classificação na tela, portais no mundo e menu (cliente)
-- =====================================================================
local S, A, M = RL.State, RL.Action, RL.ModeType

RL.Client = RL.Client or {}
local function DefaultClient()
    return {
        phase = S.LOBBY, mode = M.LAPS, rawMode = M.LAPS, session = RL.Sess.RACE,
        laps = 3, duration = 600, cut = false, inviteOnly = false,
        countdownSecs = 5, ncp = 0, cpMask = 0, flag = false,
        countdown = 0, elapsed = 0, timeLeft = 0, trackErr = "", record = nil,
        invited = {}, racers = {}, recvAt = 0,
        yellow = false, yellowReason = "", yellowAt = 0,
    }
end
if not RL.Client.racers then RL.Client = DefaultClient() end
RL.Toasts = RL.Toasts or {}

-- Textos: o código está em português e RL.L traduz para o idioma escolhido pelo jogador (veja sh_lang.lua).
local L = RL.L
local function Ord(n) return L("%dº", n) end          -- 1º / 1st

-- Idioma do jogador: padrão inglês. rl_lang_set = 1 quando ele já escolheu (a tela de escolha só aparece na 1ª vez).
RL.cvLang    = CreateClientConVar("rl_lang", RL.DefaultLang, true, false, "Idioma do Race League: en = English (US), pt = Português (Brasil).")
RL.cvLangSet = CreateClientConVar("rl_lang_set", "0", true, false, "1 = o jogador já escolheu o idioma (a tela de escolha não abre de novo).")
do
    local v = RL.cvLang:GetString()
    RL.CurLang = RL.IsLang(v) and v or RL.DefaultLang
end
cvars.AddChangeCallback("rl_lang", function(_, _, new)         -- (também vale para quem troca pelo console)
    if RL.IsLang(new) then RL.CurLang = new end
end, "RL_Lang")

local cvHudAll    = CreateClientConVar("rl_hud_all", "0", true, false, "1 = mostrar o HUD da corrida mesmo sem estar inscrito (espectador).")
local cvStandings = CreateClientConVar("rl_hud_standings", "1", true, false, "1 = mostrar a classificação no canto da tela durante a corrida.")
local cvAutoMenu  = CreateClientConVar("rl_invite_automenu", "1", true, false, "1 = abrir o menu da corrida quando você receber um convite.")
local cvMenuKey   = CreateClientConVar("rl_menu_key", "0", true, false, "Tecla (código) que abre/fecha o menu da corrida. 0 = nenhuma.")
local cvFlagPos   = CreateClientConVar("rl_flag_pos", "0", true, false, "Posição do aviso de bandeira amarela: 0 = canto superior esquerdo (abaixo do painel do piloto); 1 = embaixo da tela, no centro.")
RL.cvPitKey      = CreateClientConVar("rl_pit_key", tostring(KEY_M), true, false, "Tecla (código) que abre/fecha o menu de pit. 0 = nenhuma. Padrão: M.")
RL.cvP2PKey      = CreateClientConVar("rl_p2p_key", tostring(KEY_P), true, false, "Tecla (código) que liga/desliga o Push to Pass. 0 = nenhuma. Padrão: P.")

local cvStyle     = CreateClientConVar("rl_hud_style", "0", true, false, "Estilo do placar: 0 = básico, 1 = Stock Car (torre de cronometragem), 2 = Stock Antiga (faixa de posições no topo).")
local cvStripTime = CreateClientConVar("rl_hud_strip_time", "6", true, false, "Stock Antiga: segundos que cada grupo de pilotos fica parado antes de rolar para os próximos (só rola se nem todos couberem na tela).")

-- Proporções da faixa estilo Stock Antiga (frações da altura da tela).
local OS_TOP   = 0.050     -- onde a faixa começa
local OS_BAR   = 0.046     -- altura da faixa escura
local OS_ENTRY = 0.325     -- largura reservada para cada piloto
local OS_SWAP  = 0.65      -- duração (s) da troca de posição entre dois pilotos
local OS_SLIDE = 0.9       -- duração (s) da rolagem para o próximo grupo de pilotos
local OS_BELOW = 0.13      -- até onde a faixa (com os números pendurados) ocupa a tela; o resto da HUD desce para abaixo disso

-- Proporções da torre estilo Stock Car (ajuste aqui se quiser mudar o tamanho).
local TW_ROW   = 0.0265    -- altura de cada linha, como fração da altura da tela
local TW_WIDTH = 10.5      -- largura da torre, em alturas de linha
local TW_HEAD  = 2.7       -- altura do cabeçalho da logo, em alturas de linha
local TW_BAR   = 0.9       -- altura da barra da bandeira, em alturas de linha

-- ------------------------------------------------------------------ fontes e cores
local function MakeFonts()
    local h = ScrH()
    surface.CreateFont("RL_HUD_Big",   { font = "Roboto", size = math.floor(h * 0.16),  weight = 900 })
    surface.CreateFont("RL_HUD_Mid",   { font = "Roboto", size = math.floor(h * 0.032), weight = 700 })
    surface.CreateFont("RL_HUD_Small", { font = "Roboto", size = math.floor(h * 0.022), weight = 600 })

    -- painel compacto do piloto (canto superior esquerdo)
    surface.CreateFont("RL_Panel_Pos",   { font = "Roboto", size = math.floor(h * 0.052), weight = 900 })
    surface.CreateFont("RL_Panel_Time",  { font = "Roboto", size = math.floor(h * 0.042), weight = 900 })
    surface.CreateFont("RL_Panel_Mid",   { font = "Roboto", size = math.floor(h * 0.020), weight = 700 })
    surface.CreateFont("RL_Panel_Small", { font = "Roboto", size = math.floor(h * 0.0165), weight = 600 })

    -- faixa estilo Stock Antiga (tudo em itálico, como o gráfico de TV)
    local bh = math.floor(h * OS_BAR)
    surface.CreateFont("RL_Old_Pos",   { font = "Roboto", size = math.floor(bh * 0.56), weight = 900, italic = true })
    surface.CreateFont("RL_Old_Name",  { font = "Roboto", size = math.floor(bh * 0.52), weight = 800, italic = true })
    surface.CreateFont("RL_Old_Num",   { font = "Roboto", size = math.floor(bh * 0.52), weight = 900, italic = true })
    surface.CreateFont("RL_Old_Tag",   { font = "Roboto", size = math.floor(bh * 0.46), weight = 900, italic = true })
    surface.CreateFont("RL_Old_Small", { font = "Roboto", size = math.floor(bh * 0.38), weight = 700, italic = true })

    -- aviso de bandeira amarela
    surface.CreateFont("RL_Flag_Title",  { font = "Roboto", size = math.floor(h * 0.024),  weight = 900 })
    surface.CreateFont("RL_Flag_Sub",    { font = "Roboto", size = math.floor(h * 0.0185), weight = 700 })
    surface.CreateFont("RL_Follow_Name", { font = "Roboto", size = math.floor(h * 0.038),  weight = 900 })   -- "mantenha-se atrás de ..."

    -- placar estilo Stock Car (tamanhos proporcionais à altura da linha)
    local rh = math.floor(h * TW_ROW)
    surface.CreateFont("RL_Tower_Pos",   { font = "Roboto", size = math.floor(rh * 0.55), weight = 700 })
    surface.CreateFont("RL_Tower_Tag",   { font = "Roboto", size = math.floor(rh * 0.60), weight = 800 })
    surface.CreateFont("RL_Tower_Num",   { font = "Roboto", size = math.floor(rh * 0.60), weight = 900 })
    surface.CreateFont("RL_Tower_Gap",   { font = "Roboto", size = math.floor(rh * 0.52), weight = 700 })
    surface.CreateFont("RL_Tower_Title", { font = "Roboto", size = math.floor(rh * 0.70), weight = 900 })

    surface.CreateFont("RL_Gate",      { font = "Roboto", size = 96, weight = 900 })

    surface.CreateFont("RL_UI_Title",  { font = "Roboto", size = 26, weight = 800 })
    surface.CreateFont("RL_UI_Head",   { font = "Roboto", size = 19, weight = 700 })
    surface.CreateFont("RL_UI_Text",   { font = "Roboto", size = 16, weight = 500 })
    surface.CreateFont("RL_UI_Btn",    { font = "Roboto", size = 17, weight = 800 })
end
MakeFonts()
hook.Add("OnScreenSizeChanged", "RL_Fonts", MakeFonts)

local COL_BG   = Color(12, 14, 20, 215)
local COL_ACC  = Color(255, 196, 0)
local COL_TXT  = Color(240, 240, 240)
local COL_DIM  = Color(165, 170, 182)
local COL_GOOD = Color(90, 230, 120)
local COL_BAD  = Color(255, 90, 80)
local COL_DARK = Color(30, 34, 44)
local COL_BAD_D = Color(190, 40, 35)
local COL_BTN_GREEN = Color(40, 160, 80)
local COL_BTN_RED   = Color(200, 60, 55)
local COL_BTN_GREY  = Color(80, 92, 110)
local COL_BTN_AMBER = Color(214, 142, 0)
local COL_BTN_BLUE  = Color(52, 120, 200)

-- ------------------------------------------------------------------ utilidades
local function Trunc(s, n)
    if utf8 and utf8.len(s) and utf8.len(s) > n then
        return string.sub(s, 1, utf8.offset(s, n) - 1) .. "..."
    end
    return s
end

local function Clock(sec)       -- 125 -> "2:05"
    sec = math.max(math.ceil(sec), 0)
    return string.format("%d:%02d", math.floor(sec / 60), sec % 60)
end

local function PushToast(text, kind)
    table.insert(RL.Toasts, 1, { text = text, kind = kind or 1, t = CurTime() })
    while #RL.Toasts > 4 do table.remove(RL.Toasts) end
end

function RL.MyRacer()
    local lp = LocalPlayer()
    if not IsValid(lp) then return nil end
    local uid = lp:UserID()
    for _, r in ipairs(RL.Client.racers) do
        if r.uid == uid then return r end
    end
end

local gateCache, gateNext = {}, 0
function RL.GetGates(force)
    if force or CurTime() > gateNext then
        gateNext = CurTime() + 0.5
        gateCache = {}
        for _, e in ipairs(ents.FindByClass("rl_checkpoint")) do
            gateCache[e:GetIndex()] = e
        end
    end
    return gateCache
end

local function LapsDone(c, r) return math.floor(r.checks / math.max(c.ncp, 1)) end

-- Treino e classificação: o placar é ordenado pela melhor volta (a corrida, pela ordem de passagem nos checkpoints).
local function ByBest(c) return RL.IsBestLapSession(c.session) end

local function GapStr(g)
    if g >= 60 then return string.format("+%d:%06.3f", math.floor(g / 60), g % 60) end
    return string.format("+%.3f", g)
end

-- Coluna da direita em treino/classificação: o melhor tempo da sessão e, para os outros, a diferença
-- para ele (calculada no servidor: r.gap = melhor volta do piloto - melhor volta da sessão; -1 = sem tempo).
local function BestRight(c, r)
    if r.best <= 0 or r.gap < 0 then return "--", COL_DIM end
    if r.gap <= 0 then return RL.FormatTime(r.best), COL_ACC end
    return GapStr(r.gap), COL_DIM
end

-- Texto da coluna da direita (tempo / diferença / intervalo) de um piloto.
local function RightTextBase(c, r, i)
    if ByBest(c) then return BestRight(c, r) end     -- quem saiu (dnf) mantém o tempo que já marcou
    if r.dnf then return "DNF", COL_BAD end

    if c.mode == M.TIME then
        local txt = L("%d V", LapsDone(c, r))
        if r.finished then return txt .. "  " .. RL.FormatTime(r.finishTime), COL_GOOD end
        if c.phase == S.RACING and i > 1 and r.gap > 0 then txt = txt .. "  +" .. string.format("%.2f", r.gap) end
        return txt, (i == 1) and COL_ACC or COL_DIM
    end

    if r.finished then
        local winner = c.racers[1]
        if i == 1 or not (winner and winner.finished) then return RL.FormatTime(r.finishTime), COL_GOOD end
        local d = r.finishTime - winner.finishTime
        if d <= 0 then return RL.FormatTime(r.finishTime), COL_GOOD end     -- (punição de posição: foi mais rápido que o da frente)
        return "+" .. string.format("%.3f", d), COL_DIM
    elseif c.phase == S.RACING then
        if i == 1 then return L("LÍDER"), COL_ACC end
        if r.gap > 0 then return "+" .. string.format("%.2f", r.gap), COL_DIM end
    elseif c.phase == S.FINISHED then
        return "--", COL_DIM
    end
    return "", COL_DIM
end

-- Resumo curto das punições de um piloto: "+10s", "-2 pos", "DT" (a desqualificação é tratada à parte).
local function PenText(r)
    local parts = {}
    if (r.penTime or 0) > 0 then parts[#parts + 1] = "+" .. math.floor(r.penTime + 0.5) .. "s" end
    if (r.penPos  or 0) > 0 then parts[#parts + 1] = "-" .. r.penPos .. " pos" end
    if (r.dt      or 0) > 0 then parts[#parts + 1] = ((r.dt > 1) and (r.dt .. "x ") or "") .. "DT" end
    return table.concat(parts, " ")
end

-- Texto da direita + marcador de punições. Quando há punição de tempo, o tempo mostrado já a inclui.
local function RightText(c, r, i)
    if r.dsq then return "DSQ", COL_BAD end
    if r.inPit and not r.finished and not r.dnf and c.phase == S.RACING then return L("PIT"), COL_BTN_AMBER end
    local txt, col = RightTextBase(c, r, i)
    local pen = PenText(r)
    if pen ~= "" then
        txt = (txt ~= "" and (txt .. "  ") or "") .. "(" .. pen .. ")"
    end
    return txt, col
end

local function LapText(c, r)
    if c.phase ~= S.RACING and c.phase ~= S.FINISHED then return "-" end
    if c.mode == M.TIME then
        if c.phase == S.FINISHED or r.finished then return L("%d V", LapsDone(c, r)) end
        return L("V%d", LapsDone(c, r) + 1)
    end
    local lap = math.min(RL.LapOf(r.checks, math.max(c.ncp, 1)), c.laps)
    if r.finished then lap = c.laps end
    return lap .. "/" .. c.laps
end

local function HasInvite()
    local lp = LocalPlayer()
    local c = RL.Client
    return IsValid(lp) and c.phase == S.LOBBY and c.invited[lp:UserID()] and not RL.MyRacer()
end

function RL.SendAction(act)
    net.Start("RL_Action")
    net.WriteUInt(act, 5)
    net.SendToServer()
end

-- ------------------------------------------------------------------ rede
net.Receive("RL_Sync", function()
    local old = RL.Client
    local c = DefaultClient()
    c.recvAt = CurTime()

    c.phase         = net.ReadUInt(3)
    c.rawMode       = net.ReadUInt(2)           -- modo escolhido para a corrida (voltas / tempo)
    c.session       = net.ReadUInt(2)           -- treino / classificação / corrida
    -- treino e classificação são sempre por tempo: o resto do código só olha c.mode
    c.mode          = RL.IsBestLapSession(c.session) and M.TIME or c.rawMode
    c.laps          = net.ReadUInt(7)
    c.duration      = net.ReadUInt(14)
    c.cut           = net.ReadBool()
    c.inviteOnly    = net.ReadBool()
    c.countdownSecs = net.ReadUInt(4)
    c.ncp           = net.ReadUInt(3)
    c.cpMask        = net.ReadUInt(4)
    c.flag          = net.ReadBool()
    c.countdown     = net.ReadFloat()
    c.elapsed       = net.ReadFloat()
    c.timeLeft      = net.ReadFloat()
    c.trackErr      = RL.ReadMsg()               -- "" ou mensagem (traduzida na hora de mostrar)
    if net.ReadBool() then
        c.record = { time = net.ReadFloat(), name = net.ReadString() }
    end

    for _ = 1, net.ReadUInt(8) do c.invited[net.ReadUInt(32)] = true end

    for i = 1, net.ReadUInt(6) do
        local r = { pos = i }
        r.name       = net.ReadString()
        r.uid        = net.ReadUInt(32)
        r.checks     = net.ReadUInt(14)
        local flags  = net.ReadUInt(4)
        r.finished   = bit.band(flags, 1) ~= 0
        r.dnf        = bit.band(flags, 2) ~= 0
        r.dsq        = bit.band(flags, 4) ~= 0
        r.inPit      = bit.band(flags, 8) ~= 0         -- está no pitlane
        r.finishTime = net.ReadFloat()        -- já inclui as punições de tempo
        r.best       = net.ReadFloat()
        r.last       = net.ReadFloat()
        r.gap        = net.ReadFloat()
        r.lapElapsed = net.ReadFloat()
        r.penTime    = net.ReadFloat()
        r.penPos     = net.ReadUInt(5)
        r.dt         = net.ReadUInt(3)         -- drive-throughs pendentes
        c.racers[i]  = r
    end

    -- bandeira amarela (sempre no fim do pacote)
    if net.ReadBool() then
        c.yellow       = true
        c.yellowReason = net.ReadString()
        c.yellowAt     = CurTime() - net.ReadFloat()
    end

    if old.phase == S.COUNTDOWN and c.phase == S.RACING then
        RL.GoTime, RL.GoPlayed = CurTime(), false
    end
    if old.flag ~= c.flag and c.flag and c.phase == S.RACING then
        surface.PlaySound("buttons/bell1.wav")
    end

    RL.Client = c
    RL.GetGates(true)

    -- bandeira amarela acionada / liberada: som e aviso para quem acompanha a corrida
    local wasYellow = old.yellow and true or false
    if c.yellow ~= wasYellow then
        local lp = LocalPlayer()
        if RL.MyRacer() or cvHudAll:GetBool() or (IsValid(lp) and lp:IsAdmin()) then
            if c.yellow then
                surface.PlaySound("ambient/alarms/warningbell1.wav")
            elseif c.phase == S.RACING then
                surface.PlaySound("buttons/bell1.wav")
                PushToast(L("BANDEIRA VERDE  -  pista liberada"), 2)
            end
        end
    end

    if IsValid(RL.Menu) then RL.Menu:RLRefresh() end
end)

net.Receive("RL_Notify", function()
    local text = RL.Text(RL.ReadMsg())           -- o servidor manda a mensagem; aqui ela vira texto no idioma do jogador
    local kind = net.ReadUInt(3)
    PushToast(text, kind)

    if kind == 2 then surface.PlaySound("garrysmod/ui_return.wav")
    elseif kind == 3 then surface.PlaySound("buttons/button10.wav")
    elseif kind == 4 then surface.PlaySound("garrysmod/content_downloaded.wav") end
end)

-- mensagens de chat do servidor (anúncios da corrida, bandeiras, resultados): cada jogador lê no seu idioma
net.Receive("RL_Say", function()
    local text = RL.Text(RL.ReadMsg())
    chat.AddText(COL_ACC, "[" .. L("Corrida") .. "] ", COL_TXT, text)
end)

net.Receive("RL_Invite", function()
    local from, secs = net.ReadString(), net.ReadFloat()
    RL.MyInvite = { from = from, expires = CurTime() + secs }
    surface.PlaySound("garrysmod/content_downloaded.wav")
    PushToast(L("%s convidou você para a corrida!", from), 4)
    if cvAutoMenu:GetBool() then RL.OpenMenu() end
end)

net.Receive("RL_OpenMenu", function() RL.OpenMenu() end)

hook.Add("InitPostEntity", "RL_RequestSync", function()
    RL.SendAction(A.SYNC)
end)

-- ------------------------------------------------------------------ HUD
local toastCols = { [1] = COL_TXT, [2] = COL_GOOD, [3] = COL_BAD, [4] = COL_ACC }

local function DrawToasts()
    local sh, sw, now = ScrH(), ScrW(), CurTime()
    local y = sh * 0.30
    for _, t in ipairs(RL.Toasts) do
        local age = now - t.t
        if age < 3.5 then
            local a = age > 2.8 and math.floor(255 * (1 - (age - 2.8) / 0.7)) or 255
            local col = toastCols[t.kind] or COL_TXT
            draw.SimpleTextOutlined(t.text, "RL_HUD_Mid", sw / 2, y, Color(col.r, col.g, col.b, a),
                TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER, 2, Color(0, 0, 0, a))
            y = y + sh * 0.042
        end
    end
end

local function DrawInviteBanner()
    if not HasInvite() or IsValid(RL.Menu) then return end
    local sw, sh = ScrW(), ScrH()
    local w, h = math.floor(sh * 0.62), math.floor(sh * 0.085)
    local x, y = math.floor((sw - w) / 2), math.floor(sh * 0.06)
    local from = RL.MyInvite and RL.MyInvite.from or L("Um admin")

    draw.RoundedBox(8, x, y, w, h, COL_BG)
    draw.RoundedBox(8, x, y, 6, h, COL_ACC)
    draw.SimpleText(L("CONVITE PARA A CORRIDA"), "RL_HUD_Mid", x + 22, y + h * 0.32, COL_ACC, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
    draw.SimpleText(L("%s chamou você. Digite !corrida (ou !entrar) para participar.", from), "RL_HUD_Small",
        x + 22, y + h * 0.72, COL_TXT, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
end

local lastCount = -1
local function DrawCountdown(c)
    local sw, sh = ScrW(), ScrH()

    if c.phase == S.COUNTDOWN then
        local rem = math.max(c.countdown - (CurTime() - c.recvAt), 0)
        local num = math.ceil(rem)
        if num ~= lastCount then
            lastCount = num
            if num > 0 then surface.PlaySound("buttons/blip1.wav") end
        end
        if num > 0 then
            draw.SimpleTextOutlined(tostring(num), "RL_HUD_Big", sw / 2, sh * 0.2, COL_ACC,
                TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER, 3, Color(0, 0, 0, 220))
        end
    else
        lastCount = -1
    end

    if RL.GoTime and CurTime() - RL.GoTime < 1.5 then
        if not RL.GoPlayed then
            RL.GoPlayed = true
            surface.PlaySound("buttons/bell1.wav")
        end
        draw.SimpleTextOutlined(L("LARGOU!"), "RL_HUD_Big", sw / 2, sh * 0.2, COL_GOOD,
            TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER, 3, Color(0, 0, 0, 220))
    end
end

-- A faixa do estilo Stock Antiga está ligada? (estilo 2, classificação visível e há pilotos)
local function StripActive()
    return cvStyle:GetInt() == 2 and cvStandings:GetBool() and #RL.Client.racers > 0
end

-- Altura (em pixels) a partir da qual o resto da HUD pode usar o topo da tela: com a faixa ligada fica abaixo dela;
-- sem a faixa vale a fração `default` da altura da tela. (Usado também pelo cl_pit.lua.)
function RL.HudTopY(default)
    local sh = ScrH()
    if StripActive() then return math.floor(sh * OS_BELOW) end
    return math.floor(sh * default)
end

-- cronômetro no topo: tempo decorrido (voltas) ou tempo restante (por tempo)
local function DrawTopTimer(c)
    if c.phase ~= S.RACING then return end
    local sw, sh = ScrW(), ScrH()
    local dt = CurTime() - c.recvAt
    local outline = Color(0, 0, 0, 200)

    if c.mode == M.TIME then
        local left = math.max(c.timeLeft - dt, 0)
        if c.flag then
            local blink = math.floor(CurTime() * 2) % 2 == 0
            draw.SimpleTextOutlined(L("ÚLTIMA VOLTA! Cruze a linha de chegada"), "RL_HUD_Mid",
                sw / 2, sh * 0.03, blink and COL_BAD or COL_ACC, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER, 2, outline)
        else
            local pre = ByBest(c) and (RL.SessionTxt(c.session, "caps") .. "  -  ") or ""
            draw.SimpleTextOutlined(pre .. L("RESTAM  %s", Clock(left)), "RL_HUD_Mid", sw / 2, sh * 0.03,
                left < 30 and COL_BAD or COL_TXT, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER, 2, outline)
        end
    else
        draw.SimpleTextOutlined(RL.FormatTime(c.elapsed + dt), "RL_HUD_Mid", sw / 2, sh * 0.03, COL_TXT,
            TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER, 2, outline)
    end
end

-- Quais posições aparecem: até 8; se você estiver fora do top 7, sua linha é mostrada no fim.
local function StandingRows(c, me)
    local n, rows = #c.racers, {}
    if n <= 8 then
        for i = 1, n do rows[#rows + 1] = i end
    else
        for i = 1, 7 do rows[#rows + 1] = i end
        rows[#rows + 1] = (me and me.pos > 7) and me.pos or 8
    end
    return rows
end

local function DrawStandings(c, me)
    if not cvStandings:GetBool() then return end
    local rows = StandingRows(c, me)
    if #rows == 0 then return end

    local sh = ScrH()
    local rowH = math.floor(sh * 0.032)
    local w    = math.floor(sh * 0.42)
    local x    = ScrW() - w - math.floor(sh * 0.02)
    local y    = math.floor(sh * 0.02)

    draw.RoundedBox(6, x, y, w, rowH * (#rows + 1) + 10, COL_BG)
    local title
    if ByBest(c) then title = L("%s  -  melhor volta", RL.SessionTxt(c.session, "caps"))
    elseif c.mode == M.TIME then title = L("CLASSIFICAÇÃO  -  por tempo")
    else title = L("CLASSIFICAÇÃO  -  %d voltas", c.laps) end
    draw.SimpleText(title, "RL_HUD_Small", x + 10, y + 5, COL_ACC)

    for k, i in ipairs(rows) do
        local r  = c.racers[i]
        local ry = y + rowH * k + 6
        local isMe = (r == me)
        if isMe then draw.RoundedBox(4, x + 4, ry, w - 8, rowH, Color(255, 196, 0, 45)) end

        draw.SimpleText(i .. "  " .. Trunc(r.name, 15), "RL_HUD_Small", x + 10, ry + 3, isMe and COL_ACC or COL_TXT)
        local txt, col = RightText(c, r, i)
        draw.SimpleText(txt, "RL_HUD_Small", x + w - 10, ry + 3, col, TEXT_ALIGN_RIGHT)
    end
end

-- Painel compacto do piloto (posição, volta e tempos), no canto inferior esquerdo, logo acima da vida padrão do GMod
-- (a caixa de vida do HL2 começa em 90% da altura da tela e fica alinhada em 3,3% da altura, da esquerda).
local function DrawMyPanel(c, me)
    local sh = ScrH()
    local w, h = math.floor(sh * 0.38), math.floor(sh * 0.12)
    local x = math.floor(sh * 0.033)
    local y = math.floor(sh * 0.89) - h

    draw.RoundedBox(8, x, y, w, h, COL_BG)

    -- posição
    draw.SimpleText(me.dsq and "DSQ" or Ord(me.pos), "RL_Panel_Pos", x + w * 0.05, y + h * 0.36,
        me.dsq and COL_BAD or COL_ACC, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
    draw.SimpleText(L("de %d", #c.racers), "RL_Panel_Small", x + w * 0.05, y + h * 0.66, COL_DIM, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)

    -- volta
    local lapLabel
    if me.dsq then lapLabel = L("DESQUALIFICADO")
    elseif me.finished then lapLabel = L("FINALIZADO")
    elseif c.mode == M.TIME then lapLabel = L("VOLTA %d", LapsDone(c, me) + 1)
    else lapLabel = L("VOLTA %s", LapText(c, me)) end
    draw.SimpleText(lapLabel, "RL_Panel_Mid", x + w * 0.62, y + h * 0.20, COL_TXT, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)

    -- tempo da volta atual (ou tempo final)
    local lapNow = me.lapElapsed
    if c.phase == S.RACING and not me.finished and not me.dnf then
        lapNow = lapNow + (CurTime() - c.recvAt)
    end
    local big = me.finished and RL.FormatTime(me.finishTime) or RL.FormatTime(lapNow)
    draw.SimpleText(big, "RL_Panel_Time", x + w * 0.62, y + h * 0.50, COL_TXT, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)

    -- melhor / última volta
    draw.SimpleText(L("MELHOR %s    ÚLTIMA %s", RL.FormatTime(me.best), RL.FormatTime(me.last)),
        "RL_Panel_Small", x + w * 0.5, y + h * 0.88, COL_DIM, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
end

-- ------------------------------------------------------------------ bandeira amarela (aviso na tela)
-- Corta o texto (com "...") até caber em maxW pixels na fonte dada.
local function FitText(text, font, maxW)
    surface.SetFont(font)
    if surface.GetTextSize(text) <= maxW then return text end
    while #text > 1 and surface.GetTextSize(text .. "...") > maxW do
        text = string.sub(text, 1, (utf8.offset(text, -1) or #text) - 1)
    end
    return text .. "..."
end

-- Bandeirinha amarela (haste + pano com leve ondulação). (x, y) = canto superior esquerdo; s = altura.
local function DrawFlagIcon(x, y, s)
    local pw = math.max(2, math.floor(s * 0.08))
    surface.SetDrawColor(235, 235, 235, 255)
    surface.DrawRect(x, y, pw, s)

    local fx, fw, fh = x + pw, s * 0.78, s * 0.56
    local mx = fx + fw * 0.5
    local wv = math.sin(CurTime() * 7) * s * 0.05

    draw.NoTexture()
    surface.SetDrawColor(255, 205, 0, 255)
    surface.DrawPoly({ { x = fx, y = y }, { x = mx, y = y + wv }, { x = mx, y = y + fh + wv }, { x = fx, y = y + fh } })
    surface.DrawPoly({ { x = mx, y = y + wv }, { x = fx + fw, y = y }, { x = fx + fw, y = y + fh }, { x = mx, y = y + fh + wv } })
end

-- Padrão: canto superior esquerdo, logo ABAIXO do painel do piloto (rl_flag_pos 1 = embaixo da tela).
local function DrawYellowFlag(c, me)
    local sw, sh = ScrW(), ScrH()
    local w, h = math.floor(sh * 0.38), math.floor(sh * 0.075)
    local x, y

    if cvFlagPos:GetInt() == 1 then
        x, y = math.floor((sw - w) / 2), sh - h - math.floor(sh * 0.05)
    else
        x, y = math.floor(sh * 0.02), RL.HudTopY(0.02)          -- canto superior esquerdo (abaixo da faixa, no estilo Stock Antiga)
    end

    local pulse = 0.5 + 0.5 * math.sin(CurTime() * 5)
    draw.RoundedBox(8, x, y, w, h, Color(255, math.floor(192 + 38 * pulse), math.floor(30 * pulse), 250))

    -- selo escuro com a bandeirinha
    draw.RoundedBoxEx(8, x, y, h, h, Color(24, 26, 32), true, false, true, false)
    DrawFlagIcon(x + math.floor(h * 0.20), y + math.floor(h * 0.16), math.floor(h * 0.68))

    local tx, dark = x + h + math.floor(h * 0.18), Color(28, 24, 8)
    draw.SimpleText(L("BANDEIRA AMARELA"), "RL_Flag_Title", tx, y + h * 0.32, dark, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
    draw.SimpleText(Clock(CurTime() - c.yellowAt), "RL_Flag_Sub", x + w - math.floor(h * 0.18), y + h * 0.32,
        dark, TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER)

    local sub = (c.yellowReason ~= "") and c.yellowReason or L("Proibido ultrapassar  -  reduza a velocidade")
    sub = FitText(sub, "RL_Flag_Sub", w - h - math.floor(h * 0.36))
    draw.SimpleText(sub, "RL_Flag_Sub", tx, y + h * 0.72, dark, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
end

-- ------------------------------------------------------------------ logo do placar (estilo Stock Car)
-- A logo vem do convar replicado rl_logo (o admin define na aba Placar): link https:// (PNG/JPG, baixado e
-- guardado em data/race_league/) ou caminho de material do jogo. Vazio = materials/race_league/logo.png, se existir.
local DEFAULT_LOGO = "race_league/logo.png"
local logo = { src = nil, mat = nil, state = "none", msg = "", retryAt = nil }
RL.Logo = logo

local function LogoFile(url, ext)
    return "race_league/logo_" .. util.CRC(url) .. "." .. ext     -- link novo = nome novo = download novo
end

local function UseLogoMaterial(path)
    local m = Material(path, "smooth")
    if not m or m:IsError() then return false end
    logo.mat, logo.state, logo.msg = m, "ok", ""
    return true
end

local function LoadLogo(src)
    logo.src, logo.mat, logo.state, logo.msg, logo.retryAt = src, nil, "none", "", nil
    local want = (src ~= "") and src or DEFAULT_LOGO

    if string.find(want, "^https://") then
        for _, ext in ipairs({ "png", "jpg" }) do                  -- já baixada antes?
            local f = LogoFile(want, ext)
            if file.Exists(f, "DATA") and UseLogoMaterial("data/" .. f) then return end
        end

        logo.state = "loading"
        http.Fetch(want, function(body, _, _, code)
            if logo.src ~= src then return end                     -- o admin já trocou de logo
            if code ~= 200 or not body or #body < 16 then
                logo.state, logo.msg = "error", L("falha ao baixar (HTTP %s)", tostring(code))
                logo.retryAt = CurTime() + 60
                return
            end
            if #body > 2 * 1024 * 1024 then
                logo.state, logo.msg = "error", L("imagem grande demais (máximo 2 MB)")
                return
            end
            local ext
            if string.sub(body, 1, 4) == "\137PNG" then ext = "png"
            elseif string.byte(body, 1) == 0xFF and string.byte(body, 2) == 0xD8 then ext = "jpg" end
            if not ext then
                logo.state, logo.msg = "error", L("formato não suportado (use PNG ou JPG)")
                return
            end
            file.CreateDir("race_league")
            local f = LogoFile(want, ext)
            file.Write(f, body)
            if not UseLogoMaterial("data/" .. f) then
                logo.state, logo.msg = "error", L("não foi possível abrir a imagem")
            end
        end, function(err)
            if logo.src ~= src then return end
            logo.state, logo.msg = "error", L("falha ao baixar: %s", tostring(err))
            logo.retryAt = CurTime() + 60
        end)
        return
    end

    -- caminho de material do jogo (ex.: race_league/logo.png)
    if not file.Exists("materials/" .. want, "GAME") then
        if src ~= "" then logo.state, logo.msg = "error", L("arquivo não encontrado: materials/%s", want) end
        return                                                     -- sem logo padrão instalada: segue sem logo
    end
    if not UseLogoMaterial(want) then logo.state, logo.msg = "error", L("não foi possível abrir a imagem") end
end

local function PollLogo()
    local src = RL.cvLogo:GetString()
    if logo.src ~= src or (logo.retryAt and CurTime() >= logo.retryAt) then LoadLogo(src) end
end

-- Desenha a logo dentro do retângulo, centralizada e sem deformar. Retorna false se não há logo.
local function DrawLogoFit(x, y, w, h)
    local m = logo.mat
    if not m then return false end
    local mw, mh = m:Width(), m:Height()
    if not mw or mw < 1 or not mh or mh < 1 then mw, mh = 1, 1 end
    local pad = math.floor(h * 0.16)
    local k = math.min((w - pad * 2) / mw, (h - pad * 2) / mh)
    local dw, dh = math.floor(mw * k), math.floor(mh * k)
    surface.SetMaterial(m)
    surface.SetDrawColor(255, 255, 255, 255)
    surface.DrawTexturedRect(x + math.floor((w - dw) / 2), y + math.floor((h - dh) / 2), dw, dh)
    return true
end

-- ------------------------------------------------------------------ placar estilo Stock Car (torre de cronometragem)
-- Número e sigla do piloto vêm das NWVars do jogador (o admin define na aba Placar). Guardamos a última
-- leitura: se o piloto sair do servidor no meio da corrida, a linha dele continua igual.
local defTag = setmetatable({}, { __index = function(t, name)
    local v = RL.DefaultTag(name)
    t[name] = v
    return v
end })

local drvCache = {}
local function DriverOf(uid, name)
    local d = drvCache[uid]
    if not d then
        d = { num = nil, tag = defTag[name] }
        drvCache[uid] = d
    end
    local ply = Player(uid)
    if IsValid(ply) then
        local n, t = ply:GetNWInt("rl_num", -1), ply:GetNWString("rl_tag", "")
        d.num = (n >= 0) and n or nil
        d.tag = (t ~= "") and t or defTag[name]
    end
    return d.num, d.tag
end

local COL_TW_HEAD  = Color(12, 14, 20, 238)
local COL_TW_ROW_A = Color(24, 27, 34, 215)
local COL_TW_ROW_B = Color(38, 42, 52, 215)
local COL_TW_ME    = Color(255, 196, 0, 70)
local COL_TW_LAPS  = Color(190, 195, 205)

-- Texto da direita da linha: LÍDER, intervalo para o carro da frente, "+N Laps" (retardatário), DNF, DSQ...
-- maxChecks = checkpoints do carro mais adiantado ainda na corrida (referência para as voltas de atraso).
local function TowerRight(c, r, i, maxChecks)
    if r.dsq then return "DSQ", COL_BAD end
    if ByBest(c) then
        if c.phase == S.COUNTDOWN then return "", COL_TXT end
        if r.inPit and not r.finished and not r.dnf and c.phase == S.RACING then return L("PIT"), COL_ACC end
        local txt, col = BestRight(c, r)
        return txt, (col == COL_ACC) and COL_TXT or col
    end
    if r.dnf then return "DNF", COL_BAD end
    if c.phase == S.COUNTDOWN then return "", COL_TXT end
    if r.inPit and not r.finished and c.phase == S.RACING then return L("PIT"), COL_ACC end

    local down = math.floor((maxChecks - r.checks) / math.max(c.ncp, 1))
    if down >= 1 then return "+" .. down .. (down == 1 and " Lap" or " Laps"), COL_TW_LAPS end

    if r.finished then
        local win = c.racers[1]
        if i == 1 or not (win and win.finished and win.checks == r.checks) then
            return RL.FormatTime(r.finishTime), COL_GOOD
        end
        local d = r.finishTime - win.finishTime
        if d <= 0 then return RL.FormatTime(r.finishTime), COL_GOOD end
        return GapStr(d), COL_TXT
    end

    if c.phase == S.FINISHED then return "--", COL_DIM end
    if i == 1 then return L("LÍDER"), COL_TXT end
    if r.gap > 0 then return GapStr(r.gap), COL_TXT end
    return "", COL_TXT
end

local function DrawTower(c, me)
    if not cvStandings:GetBool() then return end
    local n = #c.racers
    if n == 0 then return end

    PollLogo()

    local sh    = ScrH()
    local rowH  = math.floor(sh * TW_ROW)
    local w     = math.floor(rowH * TW_WIDTH)
    local headH = math.floor(rowH * TW_HEAD)
    local barH  = math.floor(rowH * TW_BAR)
    local x     = ScrW() - w - math.floor(sh * 0.02)       -- canto superior direito (o esquerdo é do painel do piloto)
    local y     = math.floor(sh * 0.02)

    -- cabeçalho com a logo (sem logo: o título)
    draw.RoundedBoxEx(6, x, y, w, headH, COL_TW_HEAD, true, true, false, false)
    if not DrawLogoFit(x, y, w, headH) then
        draw.SimpleText(L("LIGA DE CORRIDA"), "RL_Tower_Title", x + w / 2, y + headH / 2, COL_ACC,
            TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
    end

    -- bloco da bandeira: verde com a corrida rolando, amarelo (pulsando) na bandeira amarela, cinza fora da corrida
    local fr, fg, fb = 110, 116, 128
    if c.phase == S.RACING then
        if c.yellow then
            local pulse = 0.5 + 0.5 * math.sin(CurTime() * 5)
            fr, fg, fb = 255, math.floor(192 + 38 * pulse), math.floor(30 * pulse)
        else
            fr, fg, fb = 46, 196, 64
        end
    end
    surface.SetDrawColor(fr, fg, fb, 255)
    surface.DrawRect(x, y + headH, w, barH)
    if ByBest(c) then       -- treino / classificação: o nome da sessão na barra (a corrida segue como era)
        draw.SimpleText(RL.SessionTxt(c.session, "caps"), "RL_Tower_Gap", x + w / 2, y + headH + barH / 2,
            Color(10, 14, 12), TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
    end

    -- referência para "+N Laps": o carro mais adiantado que ainda está na corrida
    local maxChecks = 0
    for _, r in ipairs(c.racers) do
        if not r.dnf and r.checks > maxChecks then maxChecks = r.checks end
    end

    local y0   = y + headH + barH
    local xPos = x + w * 0.075
    local xBar = math.floor(x + w * 0.145)
    local xTag = x + w * 0.185
    local xNum = x + w * 0.58
    local xGap = x + w * 0.96
    local barW = math.max(3, math.floor(rowH * 0.14))

    for i, r in ipairs(c.racers) do
        local ry   = y0 + (i - 1) * rowH
        local midY = ry + rowH / 2
        local isMe = (r == me)
        local bg   = (i % 2 == 1) and COL_TW_ROW_A or COL_TW_ROW_B

        if i == n then
            draw.RoundedBoxEx(6, x, ry, w, rowH, bg, false, false, true, true)
        else
            surface.SetDrawColor(bg.r, bg.g, bg.b, bg.a)
            surface.DrawRect(x, ry, w, rowH)
        end
        if isMe then
            surface.SetDrawColor(COL_TW_ME.r, COL_TW_ME.g, COL_TW_ME.b, COL_TW_ME.a)
            surface.DrawRect(x, ry, w, rowH)
        end

        local num, tag = DriverOf(r.uid, r.name)

        draw.SimpleText(tostring(i), "RL_Tower_Pos", xPos, midY, COL_TXT, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)

        if isMe then surface.SetDrawColor(255, 196, 0, 255) else surface.SetDrawColor(150, 156, 168, 255) end
        surface.DrawRect(xBar, math.floor(ry + rowH * 0.2), barW, math.floor(rowH * 0.6))

        draw.SimpleText(tag, "RL_Tower_Tag", xTag, midY, isMe and COL_ACC or COL_TXT, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
        if (r.penTime or 0) > 0 or (r.penPos or 0) > 0 or (r.dt or 0) > 0 then          -- pontinho vermelho: tem punição
            surface.SetFont("RL_Tower_Tag")
            local tw = surface.GetTextSize(tag)
            local d  = math.max(4, math.floor(rowH * 0.2))
            draw.RoundedBox(math.floor(d / 2), math.floor(xTag + tw + rowH * 0.18), math.floor(midY - d / 2), d, d, COL_BAD)
        end

        draw.SimpleText(num and tostring(num) or "--", "RL_Tower_Num", xNum, midY,
            num and COL_TXT or COL_DIM, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)

        local txt, col = TowerRight(c, r, i, maxChecks)
        if txt ~= "" then
            draw.SimpleText(txt, "RL_Tower_Gap", xGap, midY, col, TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER)
        end
    end
end

-- ------------------------------------------------------------------ placar estilo Stock Antiga (faixa de posições no topo)
-- Os pilotos aparecem lado a lado, do 1º (esquerda) para o último (direita): caixa dourada com a posição, o nome em
-- maiúsculas e o número do carro numa caixa branca pendurada embaixo. Quando dois pilotos trocam de lugar, um pula
-- para um lado e o outro para o outro. Se nem todos cabem na tela, a faixa rola sozinha de grupo em grupo.
local COL_OS_GOLD  = Color(255, 200, 0)
local COL_OS_GOLDX = Color(128, 108, 40)      -- piloto fora da corrida (DNF/DSQ)
local COL_OS_WHITE = Color(244, 244, 244)
local COL_OS_INK   = Color(20, 22, 26)
local COL_OS_GREEN = Color(46, 176, 64)
local COL_OS_BAND  = Color(8, 10, 16, 215)
local COL_OS_OUT   = Color(0, 0, 0, 230)

-- maiúsculas com acento (string.upper deixa as letras acentuadas como estão)
local capsCache = {}
local function CapsText(s)
    local v = capsCache[s]
    if v then return v end
    local ok, out = pcall(function()
        local t = {}
        for _, cp in utf8.codes(s) do
            if (cp >= 97 and cp <= 122) or (cp >= 0xE0 and cp <= 0xFE and cp ~= 0xF7) then cp = cp - 32 end
            t[#t + 1] = utf8.char(cp)
        end
        return table.concat(t)
    end)
    v = ok and out or string.upper(s)
    capsCache[s] = v
    return v
end

-- paralelogramo (topo deslocado para a direita em `sk` pixels), como as caixas do gráfico de TV
local function Para(x, y, w, h, sk, col)
    surface.SetDrawColor(col.r, col.g, col.b, col.a or 255)
    draw.NoTexture()
    surface.DrawPoly({
        { x = x + sk,     y = y },
        { x = x + w + sk, y = y },
        { x = x + w,      y = y + h },
        { x = x,          y = y + h },
    })
end

-- posição (em "casas" a partir da esquerda) de cada piloto, animada: guarda de onde saiu, para onde vai e quando começou
local strip = { slots = {}, frame = 0 }
RL.Strip = strip

local function StripSlot(uid, target, now)
    local s = strip.slots[uid]
    if not s then
        s = { cur = target, from = target, to = target, t0 = now, dir = 0, prog = 1 }
        strip.slots[uid] = s
    elseif s.to ~= target then
        s.from, s.to, s.t0 = s.cur, target, now                -- mudou de posição (de novo, no meio da troca: parte de onde está)
        s.dir = (target < s.from) and -1 or 1
    end
    local p = (now - s.t0) / OS_SWAP
    if p < 0 then s.t0, p = now, 0 end                         -- (relógio voltou: recomeça a troca daqui)
    if p >= 1 then
        s.cur, s.prog, s.dir = s.to, 1, 0
    else
        local e = 1 - (1 - p) ^ 3                              -- sai rápido e assenta devagar
        s.cur, s.prog = s.from + (s.to - s.from) * e, p
    end
    s.seen = strip.frame
    return s
end

-- Quantos pilotos cabem na tela e onde a janela está agora (em casas). Cabendo todos, a janela fica parada em 0;
-- senão ela pára em cada grupo de `k` pilotos por rl_hud_strip_time segundos e desliza até o próximo (o último grupo
-- sempre mostra os `k` finais, e depois a faixa volta ao começo).
local function StripWindow(n, k, now)
    if n <= k then return 0 end
    local starts, st = {}, 0
    while st + k < n do starts[#starts + 1] = st st = st + k end
    starts[#starts + 1] = n - k
    local dwell = math.max(cvStripTime:GetFloat(), 1)
    local per   = dwell + OS_SLIDE
    local t     = now % (#starts * per)
    local w     = math.floor(t / per)
    local into  = t - w * per
    local a     = starts[w + 1]
    if into < dwell then return a end
    local b = starts[(w + 1) % #starts + 1]
    local u = (into - dwell) / OS_SLIDE
    u = u * u * (3 - 2 * u)
    return a + (b - a) * u
end

local function StripLapTexts(c)
    local lead = c.racers[1]
    local leadLap = lead and (lead.finished and c.laps or (LapsDone(c, lead) + 1)) or 1
    if c.mode == M.LAPS then leadLap = math.min(leadLap, math.max(c.laps, 1)) end

    local tag = ByBest(c) and RL.SessionTxt(c.session, "caps") or L("VOLTA %d", leadLap)
    local box, boxCol
    if c.phase == S.FINISHED then
        box, boxCol = L("FIM"), COL_OS_GREEN
    elseif c.mode == M.TIME then
        local left = math.max(c.timeLeft - (CurTime() - c.recvAt), 0)
        if c.flag and c.phase == S.RACING then
            local blink = math.floor(CurTime() * 2) % 2 == 0
            box, boxCol = L("ÚLTIMA VOLTA"), blink and COL_BAD_D or COL_OS_GOLD
        else
            box, boxCol = Clock(left), (left < 30 and c.phase == S.RACING) and COL_BAD_D or COL_OS_GREEN
        end
    else
        box, boxCol = leadLap .. " / " .. c.laps, COL_OS_GREEN
    end
    return tag, box, boxCol
end

local function DrawOldStock(c, me)
    if not StripActive() then return end
    local n = #c.racers

    local sw, sh = ScrW(), ScrH()
    local now    = CurTime()
    local barH   = math.floor(sh * OS_BAR)
    local barY   = math.floor(sh * OS_TOP)
    local entryW = math.floor(sh * OS_ENTRY)
    local margin = math.floor(sh * 0.02)
    local sk     = math.floor(barH * 0.22)                      -- inclinação das caixas
    local posW, posH = math.floor(barH * 1.25), math.floor(barH * 0.72)
    local posY   = math.floor(barH * 0.12)
    local numW, numH = math.floor(barH * 1.15), math.floor(barH * 0.66)
    local numY   = barH - math.floor(barH * 0.08)              -- a caixa do número pende da borda de baixo da faixa
    local ulH    = math.max(2, math.floor(barH * 0.07))

    -- referência para "+N Laps": o carro mais adiantado que ainda está na corrida
    local maxChecks = 0
    for _, r in ipairs(c.racers) do
        if not r.dnf and r.checks > maxChecks then maxChecks = r.checks end
    end

    -- faixa escura de ponta a ponta
    surface.SetDrawColor(COL_OS_BAND.r, COL_OS_BAND.g, COL_OS_BAND.b, COL_OS_BAND.a)
    surface.DrawRect(0, barY, sw, barH)

    -- etiquetas acima da faixa: "VOLTA N" (ou o nome da sessão) à esquerda, contador verde no centro
    local tagH = math.floor(barH * 0.62)
    local tagY = barY - tagH - math.floor(barH * 0.05)
    local tag, box, boxCol = StripLapTexts(c)
    surface.SetFont("RL_Old_Tag")
    local tagW = math.max(math.floor(barH * 3.2), surface.GetTextSize(tag) + math.floor(barH * 0.9))
    local boxW = math.max(math.floor(barH * 2.7), surface.GetTextSize(box) + math.floor(barH * 0.9))
    Para(margin, tagY, tagW, tagH, sk, COL_OS_WHITE)
    draw.SimpleText(tag, "RL_Old_Tag", margin + (tagW + sk) / 2, tagY + tagH / 2, COL_OS_INK, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
    local boxX = math.floor((sw - boxW) / 2)
    Para(boxX, tagY, boxW, tagH, sk, boxCol)
    draw.SimpleText(box, "RL_Old_Tag", boxX + (boxW + sk) / 2, tagY + tagH / 2, COL_OS_WHITE, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)

    -- um piloto
    local function DrawEntry(r, i, x0, yOff)
        local isMe = (r == me)
        local out  = r.dnf or r.dsq
        local gold = out and COL_OS_GOLDX or COL_OS_GOLD
        local y    = barY + yOff
        local num  = DriverOf(r.uid, r.name)

        if isMe then
            surface.SetDrawColor(255, 196, 0, 38)
            surface.DrawRect(x0 - math.floor(barH * 0.1), y, entryW - math.floor(barH * 0.2), barH)
        end

        Para(x0, y + posY, posW, posH, sk, gold)
        local posTxt = Ord(i)
        draw.SimpleText(posTxt, (#posTxt > 3) and "RL_Old_Small" or "RL_Old_Pos", x0 + (posW + sk) / 2, y + posY + posH / 2, COL_OS_INK, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)

        local nx    = math.floor(x0 + posW + sk + barH * 0.3)
        local nameW = math.max(math.floor(x0 + entryW - nx - barH * 0.8), 10)
        local ncol  = out and COL_DIM or (isMe and COL_OS_GOLD or COL_TXT)
        draw.SimpleText(FitText(CapsText(r.name), "RL_Old_Name", nameW), "RL_Old_Name", nx, y + barH * 0.42, ncol,
            TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
        surface.SetDrawColor(gold.r, gold.g, gold.b, 235)
        surface.DrawRect(nx, y + math.floor(barH * 0.80), nameW, ulH)

        if (r.penTime or 0) > 0 or (r.penPos or 0) > 0 or (r.dt or 0) > 0 then          -- pontinho vermelho: tem punição
            local d = math.max(4, math.floor(barH * 0.16))
            draw.RoundedBox(math.floor(d / 2), math.floor(nx - barH * 0.2), math.floor(y + barH * 0.42 - d / 2), d, d, COL_BAD)
        end

        Para(x0, y + numY, numW, numH, sk, isMe and gold or COL_OS_WHITE)
        draw.SimpleText(num and tostring(num) or "--", "RL_Old_Num", x0 + (numW + sk) / 2, y + numY + numH / 2,
            COL_OS_INK, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)

        -- diferença / PIT / DNF / DSQ ao lado do número (mesmos textos da torre Stock Car)
        local txt, col = TowerRight(c, r, i, maxChecks)
        if txt ~= "" and txt ~= L("LÍDER") then
            draw.SimpleTextOutlined(txt, "RL_Old_Small", nx, y + numY + numH / 2, col, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER, 1, COL_OS_OUT)
        end
    end

    -- janela de pilotos visível e posição de cada um (com a animação de troca)
    local k      = math.max(1, math.floor((sw - margin * 2) / entryW))
    local offset = StripWindow(n, k, now)
    strip.frame  = strip.frame + 1

    local moving = {}
    for i, r in ipairs(c.racers) do
        local s  = StripSlot(r.uid, i - 1, now)
        local x0 = math.floor(margin + (s.cur - offset) * entryW)
        if x0 + entryW > 0 and x0 < sw then
            if s.prog < 1 then
                moving[#moving + 1] = { r = r, i = i, x = x0, s = s }
            else
                DrawEntry(r, i, x0, 0)
            end
        end
    end
    -- quem está trocando de lugar é desenhado por cima: quem ganhou a posição (vai para a esquerda) pula por cima, para
    -- cima; quem perdeu (vai para a direita) dá um pulinho para baixo
    table.sort(moving, function(a, b) return a.s.dir > b.s.dir end)
    for _, m in ipairs(moving) do
        local hop = math.sin(math.pi * m.s.prog)
        local yOff = (m.s.dir < 0) and -hop * barH * 0.45 or hop * barH * 0.25
        DrawEntry(m.r, m.i, m.x, math.floor(yOff))
    end

    for uid, s in pairs(strip.slots) do                       -- esquece quem saiu da lista
        if s.seen ~= strip.frame then strip.slots[uid] = nil end
    end
end

-- Escolhe o estilo do placar (opção de cada jogador).
local function DrawScoreboard(c, me)
    local style = cvStyle:GetInt()
    if style == 1 then DrawTower(c, me)
    elseif style == 2 then DrawOldStock(c, me)
    else DrawStandings(c, me) end
end

-- ------------------------------------------------------------------ bandeira amarela: "mantenha-se atrás de ..."
-- Durante a bandeira amarela cada piloto recebe uma notificação no centro da tela:
--   * com carros à frente: "Mantenha-se atrás de <piloto> nº <número do carro>" - o carro logo à frente na classificação.
--     Quem está no pit, abandonou, foi desqualificado ou já terminou é pulado: vale o próximo que esteja na pista;
--   * em primeiro (ou se todos os da frente estão no pit): só "Reduza a velocidade".
-- Treino e classificação não têm carro "da frente" (o placar é por melhor volta): ali só aparece "Reduza a velocidade".
function RL.YellowTarget(c, me)
    if not me or ByBest(c) then return nil end
    for i = me.pos - 1, 1, -1 do
        local r = c.racers[i]
        if r and not (r.inPit or r.dnf or r.dsq or r.finished) then return r end
    end
    return nil
end

local follow = { uid = nil, since = -10 }          -- quem é o alvo agora e quando mudou (a notificação pisca na troca)
RL.YellowFollow = follow

local function DrawYellowFollow(c, me)
    -- no pit o limitador já está na tela; quem saiu da corrida não precisa do aviso
    if me.inPit or me.dnf or me.dsq or me.finished then follow.uid = nil return end

    local target = RL.YellowTarget(c, me)
    local uid, now = target and target.uid or 0, CurTime()
    if follow.uid ~= uid then
        if follow.uid ~= nil then follow.since = now end          -- (o 1º aviso não pisca: o alarme da bandeira já chama a atenção)
        follow.uid = uid
    end

    local sw, sh = ScrW(), ScrH()
    local w, h = math.floor(sh * 0.62), math.floor(sh * 0.10)
    local x, y = math.floor((sw - w) / 2), math.floor(sh * 0.17)
    local pulse = 0.5 + 0.5 * math.sin(now * 5)
    local dark  = Color(28, 24, 8)

    draw.RoundedBox(10, x, y, w, h, Color(255, math.floor(192 + 38 * pulse), math.floor(30 * pulse), 248))
    draw.RoundedBoxEx(10, x, y, h, h, Color(24, 26, 32), true, false, true, false)
    DrawFlagIcon(x + math.floor(h * 0.20), y + math.floor(h * 0.16), math.floor(h * 0.68))

    local tx, pad = x + h + math.floor(h * 0.18), math.floor(h * 0.18)
    if target then
        draw.SimpleText(L("MANTENHA-SE ATRÁS DE"), "RL_Flag_Sub", tx, y + h * 0.27, dark, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)

        local num = DriverOf(target.uid, target.name)
        local numTxt, boxW = num and L("nº %d", num), 0
        if numTxt then
            surface.SetFont("RL_Follow_Name")
            boxW = surface.GetTextSize(numTxt) + math.floor(h * 0.42)
        end
        local nameW = w - (tx - x) - pad - ((boxW > 0) and (boxW + math.floor(h * 0.15)) or 0)
        draw.SimpleText(FitText(target.name, "RL_Follow_Name", nameW), "RL_Follow_Name", tx, y + h * 0.67, dark,
            TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
        if numTxt then                                                -- número do carro numa caixa escura, à direita
            local bx, bh = x + w - pad - boxW, math.floor(h * 0.50)
            draw.RoundedBox(6, bx, y + math.floor(h * 0.30), boxW, bh, Color(24, 26, 32))
            draw.SimpleText(numTxt, "RL_Follow_Name", bx + boxW / 2, y + math.floor(h * 0.30) + bh / 2, COL_ACC,
                TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
        end
    else
        draw.SimpleText(L("REDUZA A VELOCIDADE"), "RL_Follow_Name", tx, y + h * 0.38, dark, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
        draw.SimpleText(L("Bandeira amarela: proibido ultrapassar"), "RL_Flag_Sub", tx, y + h * 0.76, dark, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
    end

    local flash = 1 - (now - follow.since) / 0.8               -- troca de alvo: clarão branco que some em 0,8 s
    if flash > 0 then draw.RoundedBox(10, x, y, w, h, Color(255, 255, 255, math.floor(210 * flash))) end
end

hook.Add("HUDPaint", "RL_HUD", function()
    local c = RL.Client
    local me = RL.MyRacer()

    if (me or cvHudAll:GetBool()) and c.phase ~= S.LOBBY then
        DrawCountdown(c)
        if not StripActive() then DrawTopTimer(c) end          -- na faixa Stock Antiga o contador verde faz esse papel
        DrawScoreboard(c, me)
        if me then
            DrawMyPanel(c, me)
        end
    end

    -- quem está inscrito, espectadores (rl_hud_all) e admins (direção de prova) veem a bandeira
    if c.yellow and c.phase == S.RACING then
        local lp = LocalPlayer()
        if me or cvHudAll:GetBool() or (IsValid(lp) and lp:IsAdmin()) then
            DrawYellowFlag(c, me)
        end
        if me then DrawYellowFollow(c, me) end                -- "mantenha-se atrás de ..." só para quem está correndo
    else
        follow.uid = nil                                       -- bandeira verde: o próximo aviso volta a ser o primeiro
    end

    DrawInviteBanner()
    DrawToasts()
end)

-- ------------------------------------------------------------------ portais no mundo
-- Os portais só aparecem FORA da corrida (lobby, contagem, resultado e edição da pista).
-- Da largada até o fim da corrida eles ficam invisíveis.
local UP = Vector(0, 0, 1)

local function DrawRect(center, line, up, width, height, col, alpha)
    local hw, hh = width * 0.5, height * 0.5
    local bl = center - line * hw - up * hh
    local br = center + line * hw - up * hh
    local tr = center + line * hw + up * hh
    local tl = center - line * hw + up * hh

    local fill = Color(col.r, col.g, col.b, alpha)
    render.SetColorMaterial()
    render.DrawQuad(bl, br, tr, tl, fill)     -- dois lados
    render.DrawQuad(tl, tr, br, bl, fill)

    local edge = Color(col.r, col.g, col.b, 255)
    render.DrawLine(bl, tl, edge, true)
    render.DrawLine(br, tr, edge, true)
    render.DrawLine(tl, tr, edge, true)
    render.DrawLine(bl, br, edge, true)
end

-- seta no centro do portal apontando o sentido correto da corrida
local function DrawArrow(center, fwd, col)
    local tip  = center + fwd * 110
    local side = Vector(fwd.y, -fwd.x, 0)
    local c = Color(col.r, col.g, col.b, 255)
    render.DrawLine(center, tip, c, true)
    render.DrawLine(tip, tip - fwd * 35 + side * 22, c, true)
    render.DrawLine(tip, tip - fwd * 35 - side * 22, c, true)
end

-- texto em pé sobre o portal, legível dos dois lados
local function DrawLabel(pos, baseAng, text, col)
    for side = 0, 1 do
        local ang = Angle(baseAng.p, baseAng.y, baseAng.r)
        if side == 1 then ang:RotateAroundAxis(ang:Up(), 180) end
        ang:RotateAroundAxis(ang:Up(), 90)
        ang:RotateAroundAxis(ang:Forward(), 90)

        cam.Start3D2D(pos, ang, 0.5)
            draw.SimpleTextOutlined(text, "RL_Gate", 0, 0, col, TEXT_ALIGN_CENTER, TEXT_ALIGN_BOTTOM, 3, Color(0, 0, 0, 230))
        cam.End3D2D()
    end
end

-- Pré-visualização enquanto a Ferramenta de Checkpoint está na mão.
local function DrawToolPreview()
    local lp = LocalPlayer()
    if not IsValid(lp) then return end
    local wep = lp:GetActiveWeapon()
    if not IsValid(wep) or wep:GetClass() ~= "rl_checkpoint_tool" then return end

    local tr = RL.ToolTrace(lp)
    local yellow, green, red = Color(255, 196, 0), Color(90, 230, 120), Color(255, 90, 80)

    if wep:GetMode() ~= 0 then                     -- entrada/saída do pitlane e fileira de pit
        if RL.DrawPitToolPreview then RL.DrawPitToolPreview(wep, lp, tr) end
        return
    end

    if not wep:GetHasA() then
        if tr.Hit then render.DrawWireframeSphere(tr.HitPos, 10, 8, 8, yellow, true) end
        return
    end

    local a = wep:GetPointA()
    render.DrawWireframeSphere(a, 12, 8, 8, green, true)
    if not tr.Hit then return end

    local g = RL.GateFromPoints(a, tr.HitPos, lp:EyePos(), lp:GetAimVector(), RL.cvGateHeight:GetInt())
    if not g then
        render.DrawLine(a, tr.HitPos, red, true)
        return
    end

    DrawRect(g.center, g.line, UP, g.width, g.height, green, 40 + 25 * math.sin(CurTime() * 6))
    DrawArrow(g.center, g.forward, green)

    local idx = RL.FirstFree(RL.Client.cpMask or 0) or 0
    DrawLabel(g.center + UP * (g.height * 0.5 + 30), Angle(0, g.yaw, 0),
        "CP" .. idx .. "   " .. math.floor(g.width) .. " x " .. math.floor(g.height), green)
end

hook.Add("PostDrawTranslucentRenderables", "RL_DrawGates", function(depth, skybox, skybox3d)
    if skybox or skybox3d then return end
    if RL.Client.phase == S.RACING then return end      -- invisíveis durante a corrida

    local eye = EyePos()
    for idx, g in pairs(RL.GetGates()) do
        if IsValid(g) and idx >= 1 then
            local col = (idx == 1) and Color(255, 255, 255) or Color(60, 190, 255)
            local pos = g:GetPos()

            DrawRect(pos, g:GetRight(), g:GetUp(), g:GetGateWidth(), g:GetGateHeight(), col, 30)
            DrawArrow(pos, g:GetForward(), col)

            if eye:DistToSqr(pos) < 6000 * 6000 then
                DrawLabel(pos + g:GetUp() * (g:GetGateHeight() * 0.5 + 30), g:GetAngles(),
                    idx == 1 and L("LARGADA / CHEGADA") or L("CHECKPOINT %d", idx), col)
            end
        end
    end

    DrawToolPreview()
end)

-- =====================================================================
--  MENU (Derma)
-- =====================================================================
local function Shade(col, k)
    return Color(math.min(255, math.floor(col.r * k)), math.min(255, math.floor(col.g * k)),
                 math.min(255, math.floor(col.b * k)), 255)
end

local function PaintLight(s, w, h)
    draw.RoundedBox(6, 0, 0, w, h, Color(238, 240, 245))
end

local function Lbl(parent, text, font, col, tall)
    local l = vgui.Create("DLabel", parent)
    l:Dock(TOP)
    l:SetFont(font or "RL_UI_Text")
    l:SetTextColor(col or COL_DARK)
    l:SetText(text or "")
    if tall then l:SetTall(tall) end
    return l
end

-- Botão colorido. Estado controlado por SetBtn().
local function Btn(parent, text, col)
    local b = vgui.Create("DButton", parent)
    b:SetText(text or "")
    b:SetFont("RL_UI_Btn")
    b:SetTextColor(Color(255, 255, 255))
    b.RLCol, b.RLEnabled = col or COL_BTN_GREY, true
    b.Paint = function(s, w, h)
        local c = s.RLCol
        if not s.RLEnabled then c = Color(150, 156, 168)
        elseif s:IsDown() then c = Shade(c, 0.8)
        elseif s:IsHovered() then c = Shade(c, 1.18) end
        draw.RoundedBox(6, 0, 0, w, h, c)
    end
    b.DoClick = function(s)
        if s.RLEnabled and s.RLAction then
            surface.PlaySound("garrysmod/ui_click.wav")
            RL.SendAction(s.RLAction)
        end
    end
    return b
end

local function SetBtn(b, text, col, enabled, action)
    b:SetText(text)
    b.RLCol, b.RLEnabled, b.RLAction = col, enabled, action
    b:SetMouseInputEnabled(enabled)
    b:SetVisible(text ~= "")
end

-- atualiza as linhas de um DListView sem recriar (mantém scroll) quando o número de linhas não muda
local function SyncRows(lv, rows)
    lv.RLLines = lv.RLLines or {}
    if #lv.RLLines ~= #rows then
        lv:Clear()
        lv.RLLines = {}
        for i, row in ipairs(rows) do
            lv.RLLines[i] = lv:AddLine(unpack(row))
        end
    else
        for i, row in ipairs(rows) do
            for ci, txt in ipairs(row) do lv.RLLines[i]:SetColumnText(ci, txt) end
        end
    end
end

local function SendUids(act, all, uids)
    net.Start("RL_Action")
    net.WriteUInt(act, 5)
    net.WriteBool(all)
    if not all then
        net.WriteUInt(#uids, 8)
        for _, id in ipairs(uids) do net.WriteUInt(id, 32) end
    end
    net.SendToServer()
end

local function Slider(parent, text, min, max, val, onchange)
    local s = vgui.Create("DNumSlider", parent)
    s:Dock(TOP)
    s:SetTall(30)
    s:DockMargin(0, 6, 0, 0)
    s:SetText(text)
    s:SetMin(min)
    s:SetMax(max)
    s:SetDecimals(0)
    s:SetValue(val)
    s:SetDark(true)
    s.OnValueChanged = onchange
    return s
end

local function Check(parent, text, onchange)
    local c = vgui.Create("DCheckBoxLabel", parent)
    c:Dock(TOP)
    c:SetTall(22)
    c:DockMargin(0, 10, 0, 0)
    c:SetText(text)
    c:SetTextColor(COL_DARK)
    c:SetValue(false)
    c.OnChange = onchange
    return c
end

-- ------------------------------------------------------------------ aba: Corrida (todos)
local function PhaseText(c)
    if c.phase == S.LOBBY then
        return c.inviteOnly and L("Inscrições abertas  -  somente por convite") or L("Inscrições abertas")
    elseif c.phase == S.COUNTDOWN then
        return L("Largada em %d...", math.ceil(math.max(c.countdown - (CurTime() - c.recvAt), 0)))
    elseif c.phase == S.RACING then
        return c.flag and L("ÚLTIMA VOLTA!") or L("%s em andamento", RL.SessionTxt(c.session, "name"))
    end
    return RL.SessionTxt(c.session, "ended")
end

local function ConfigText(c)
    if ByBest(c) then
        return L("%s: %d min (%s)  -  vale a MELHOR VOLTA  -  %d checkpoint(s)",
            RL.SessionTxt(c.session, "name"), math.floor(c.duration / 60),
            c.cut and L("encerra seco no fim do tempo") or L("termina ao cruzar a linha"), c.ncp)
    end
    if c.mode == M.TIME then
        return L("Corrida por TEMPO: %d min (%s)  -  %d checkpoint(s)", math.floor(c.duration / 60),
            c.cut and L("encerra seco no fim do tempo") or L("termina ao cruzar a linha"), c.ncp)
    end
    return L("Corrida por VOLTAS: %d volta(s)  -  %d checkpoint(s)", c.laps, c.ncp)
end

local function BuildRaceTab(sheet)
    local p = vgui.Create("DPanel", sheet)
    p.Paint = PaintLight
    p:DockPadding(12, 10, 12, 10)

    local lblStatus = Lbl(p, "", "RL_UI_Title", COL_DARK, 34)
    local lblInfo   = Lbl(p, "", "RL_UI_Text", COL_DARK, 22)
    local lblRecord = Lbl(p, "", "RL_UI_Text", COL_DARK, 22)
    local lblErr    = Lbl(p, "", "RL_UI_Text", COL_BAD_D, 22)

    -- faixa de convite
    local inv = vgui.Create("DPanel", p)
    inv:Dock(TOP)
    inv:SetTall(54)
    inv:DockMargin(0, 6, 0, 6)
    inv:DockPadding(10, 8, 10, 8)
    inv.Paint = function(s, w, h) draw.RoundedBox(6, 0, 0, w, h, Color(255, 238, 190)) end
    local btnAcc = Btn(inv, L("ACEITAR"), COL_BTN_GREEN)
    btnAcc:Dock(RIGHT)
    btnAcc:SetWide(120)
    btnAcc.RLAction = A.JOIN
    local btnDec = Btn(inv, L("RECUSAR"), COL_BTN_RED)
    btnDec:Dock(RIGHT)
    btnDec:SetWide(120)
    btnDec:DockMargin(0, 0, 8, 0)
    btnDec.RLAction = A.DECLINE
    local invLbl = vgui.Create("DLabel", inv)
    invLbl:Dock(FILL)
    invLbl:SetFont("RL_UI_Head")
    invLbl:SetTextColor(COL_DARK)
    inv:SetVisible(false)

    -- botões principais
    local row = vgui.Create("DPanel", p)
    row:Dock(TOP)
    row:SetTall(46)
    row:DockMargin(0, 6, 0, 8)
    row.Paint = function() end
    local btnMain = Btn(row, "", COL_BTN_GREEN)
    btnMain:Dock(LEFT)
    btnMain:SetWide(270)
    local btnAdmin = Btn(row, "", COL_BTN_AMBER)
    btnAdmin:Dock(LEFT)
    btnAdmin:SetWide(270)
    btnAdmin:DockMargin(10, 0, 0, 0)

    -- classificação
    local lv = vgui.Create("DListView", p)
    lv:Dock(FILL)
    lv:SetMultiSelect(false)
    lv:AddColumn("#"):SetFixedWidth(40)
    lv:AddColumn(L("Piloto"))
    lv:AddColumn(L("Volta")):SetFixedWidth(90)
    lv:AddColumn(L("Melhor volta")):SetFixedWidth(120)
    lv:AddColumn(L("Tempo / Dif.")):SetFixedWidth(170)

    p.RLRefresh = function()
        local c, me = RL.Client, RL.MyRacer()
        local lp = LocalPlayer()
        local isAdmin = IsValid(lp) and lp:IsAdmin()

        lblStatus:SetText(PhaseText(c))
        lblInfo:SetText(ConfigText(c))
        lblRecord:SetText(c.record and L("Recorde da pista: %s  -  %s", RL.FormatTime(c.record.time), c.record.name) or L("Recorde da pista: ainda não existe"))
        lblErr:SetText((c.phase == S.LOBBY) and RL.Text(c.trackErr) or "")

        -- convite
        local invited = HasInvite()
        inv:SetVisible(invited and true or false)
        if invited then
            invLbl:SetText(L("%s convidou você para a corrida!", RL.MyInvite and RL.MyInvite.from or L("Um admin")))
        end

        -- botão do jogador
        if c.phase == S.LOBBY then
            if me then SetBtn(btnMain, L("SAIR %s", RL.SessionTxt(c.session, "capsof")), COL_BTN_RED, true, A.LEAVE)
            elseif c.inviteOnly and not isAdmin and not (IsValid(lp) and c.invited[lp:UserID()]) then
                SetBtn(btnMain, L("SOMENTE POR CONVITE"), COL_BTN_GREY, false, nil)
            else SetBtn(btnMain, L("PARTICIPAR %s", RL.SessionTxt(c.session, "capsof")), COL_BTN_GREEN, true, A.JOIN) end
        elseif c.phase == S.RACING and me and not me.finished and not me.dnf then
            SetBtn(btnMain, L("DESISTIR"), COL_BTN_RED, true, A.LEAVE)
        else
            SetBtn(btnMain, "", COL_BTN_GREY, false, nil)
        end

        -- botão do admin
        if not isAdmin then
            SetBtn(btnAdmin, "", COL_BTN_GREY, false, nil)
        elseif c.phase == S.LOBBY then
            SetBtn(btnAdmin, L("INICIAR %s", RL.SessionTxt(c.session, "caps")), COL_BTN_AMBER, #c.racers >= 1 and c.trackErr == "", A.START)
        elseif c.phase == S.COUNTDOWN then
            SetBtn(btnAdmin, L("CANCELAR LARGADA"), COL_BTN_GREY, true, A.RESET)
        elseif c.phase == S.RACING then
            SetBtn(btnAdmin, L("ENCERRAR %s", RL.SessionTxt(c.session, "caps")), COL_BTN_GREY, true, A.END)
        else
            SetBtn(btnAdmin, ByBest(c) and L("NOVA SESSÃO") or L("NOVA CORRIDA"), COL_BTN_AMBER, true, A.RESET)
        end

        local rows = {}
        for i, r in ipairs(c.racers) do
            rows[i] = {
                (c.phase == S.LOBBY) and "-" or tostring(i),
                r.name, LapText(c, r), RL.FormatTime(r.best), (RightText(c, r, i)),
            }
        end
        SyncRows(lv, rows)
    end

    return p, L("Corrida"), "icon16/flag_blue.png"
end

-- ------------------------------------------------------------------ aba: Configurar (admin)
local function SendConfig(p)
    if p.RLUpdating then return end
    p.RLLastEdit = CurTime()
    timer.Create("RL_CfgSend", 0.35, 1, function()
        if not IsValid(p) then return end
        net.Start("RL_Action")
        net.WriteUInt(A.CONFIG, 5)
        net.WriteUInt(p.mode or M.LAPS, 2)
        net.WriteUInt(math.Clamp(math.floor(p.sLaps:GetValue() + 0.5), 1, RL.MaxLaps), 7)
        net.WriteUInt(math.Clamp(math.floor(p.sMin:GetValue() + 0.5), 1, RL.MaxMinutes), 8)
        net.WriteBool(p.chkCut:GetChecked())
        net.WriteBool(p.chkInv:GetChecked())
        net.WriteUInt(math.Clamp(math.floor(p.sCd:GetValue() + 0.5), 3, 15), 4)
        net.WriteUInt(p.session or RL.Sess.RACE, 2)
        net.SendToServer()
    end)
end

local function BuildConfigTab(sheet)
    local p = vgui.Create("DPanel", sheet)
    p.Paint = PaintLight
    p:DockPadding(14, 12, 14, 12)
    p.mode    = M.LAPS
    p.session = RL.Sess.RACE

    p.lblLock = Lbl(p, L("Configurações travadas: a sessão já foi iniciada. Encerre e comece uma nova para mudar."), "RL_UI_Head", COL_BAD_D, 26)
    p.lblLock:SetVisible(false)

    -- tipo de sessão: treino, classificação ou corrida
    Lbl(p, L("Tipo de sessão"), "RL_UI_Head", COL_DARK, 24)
    p.cbSess = vgui.Create("DComboBox", p)
    p.cbSess:Dock(TOP)
    p.cbSess:SetTall(28)
    if p.cbSess.SetSortItems then p.cbSess:SetSortItems(false) end
    p.cbSess:AddChoice(L("Treino  -  placar ordenado pela melhor volta"), RL.Sess.PRACTICE)
    p.cbSess:AddChoice(L("Classificação  -  placar ordenado pela melhor volta (define o grid)"), RL.Sess.QUALI)
    p.cbSess:AddChoice(L("Corrida  -  placar ordenado pela ordem de passagem nos checkpoints"), RL.Sess.RACE)
    p.cbSess:ChooseOptionID(RL.Sess.RACE)
    p.cbSess.OnSelect = function(_, _, _, data)
        p.session = data
        p:RLUpdateVis()
        SendConfig(p)
    end
    p.lblSess = Lbl(p, "", "RL_UI_Text", COL_DIM, 20)
    Lbl(p, "", "RL_UI_Text", COL_DARK, 6)

    p.lblType = Lbl(p, L("Tipo de corrida"), "RL_UI_Head", COL_DARK, 24)
    p.cb = vgui.Create("DComboBox", p)
    p.cb:Dock(TOP)
    p.cb:SetTall(28)
    if p.cb.SetSortItems then p.cb:SetSortItems(false) end
    p.cb:AddChoice(L("Por VOLTAS  -  vence quem completar todas as voltas primeiro"), M.LAPS)
    p.cb:AddChoice(L("Por TEMPO  -  vence quem fizer mais voltas no tempo definido"), M.TIME)
    p.cb:ChooseOptionID(1)
    p.cb.OnSelect = function(_, _, _, data)
        p.mode = data
        p:RLUpdateVis()
        SendConfig(p)
    end

    p.sLaps = Slider(p, L("Número de voltas"), 1, RL.MaxLaps, 3, function() SendConfig(p) end)
    p.sMin  = Slider(p, L("Duração da corrida (minutos)"), 1, RL.MaxMinutes, 10, function() SendConfig(p) end)

    p.chkCut = Check(p, L("Encerrar seco quando o tempo acabar (sem última volta)"), function() SendConfig(p) end)
    p.lblCut = Lbl(p, L("Desmarcado: ao acabar o tempo vem a última volta, sem limite de tempo para cruzar a linha."), "RL_UI_Text", COL_DIM, 20)

    Lbl(p, "", "RL_UI_Text", COL_DARK, 6)
    p.chkInv = Check(p, L("Somente por convite (jogadores só entram se forem convidados ou adicionados)"), function() SendConfig(p) end)
    p.sCd    = Slider(p, L("Contagem regressiva (segundos)"), 3, 15, 5, function() SendConfig(p) end)

    p.RLUpdateVis = function(self)
        -- treino e classificação são sempre por tempo: sem "tipo de corrida" e sem número de voltas
        local race  = self.session == RL.Sess.RACE
        local timed = (not race) or self.mode == M.TIME
        self.lblType:SetVisible(race)
        self.cb:SetVisible(race)
        self.sLaps:SetVisible(race and self.mode == M.LAPS)
        self.sMin:SetVisible(timed)
        self.chkCut:SetVisible(timed)
        self.lblCut:SetVisible(timed)
        self.sMin:SetText(race and L("Duração da corrida (minutos)") or L("Duração da sessão (minutos)"))
        if race then
            self.lblSess:SetText(L("Quem cruzar a linha primeiro vence; o placar segue a posição de cada carro na pista."))
        else
            self.lblSess:SetText(L("Por tempo. Vale a MELHOR VOLTA de cada piloto: quem ainda não marcou tempo fica no fim da lista."))
        end
    end
    p:RLUpdateVis()

    p.RLRefresh = function()
        local c = RL.Client
        if CurTime() - (p.RLLastEdit or 0) > 1.5 then
            p.RLUpdating = true
            if p.session ~= c.session then
                p.session = c.session
                p.cbSess:ChooseOptionID(c.session)
            end
            if p.mode ~= c.rawMode then          -- (c.mode vira "tempo" em treino/classificação; o rawMode é o que o admin escolheu)
                p.mode = c.rawMode
                p.cb:ChooseOptionID(c.rawMode)
            end
            if math.floor(p.sLaps:GetValue() + 0.5) ~= c.laps then p.sLaps:SetValue(c.laps) end
            local mins = math.max(math.floor(c.duration / 60 + 0.5), 1)
            if math.floor(p.sMin:GetValue() + 0.5) ~= mins then p.sMin:SetValue(mins) end
            if math.floor(p.sCd:GetValue() + 0.5) ~= c.countdownSecs then p.sCd:SetValue(c.countdownSecs) end
            if p.chkCut:GetChecked() ~= c.cut then p.chkCut:SetValue(c.cut) end
            if p.chkInv:GetChecked() ~= c.inviteOnly then p.chkInv:SetValue(c.inviteOnly) end
            p.RLUpdating = false
        end
        p:RLUpdateVis()

        local locked = c.phase ~= S.LOBBY
        p.lblLock:SetVisible(locked)
        for _, ctl in ipairs({ p.cbSess, p.cb, p.sLaps, p.sMin, p.sCd, p.chkCut, p.chkInv }) do ctl:SetEnabled(not locked) end
    end

    return p, L("Configurar"), "icon16/cog.png"
end

-- ------------------------------------------------------------------ aba: Participantes (admin)
local function SelectedUids(lv)
    local t = {}
    for _, line in ipairs(lv:GetSelected()) do
        if line.RLUid then t[#t + 1] = line.RLUid end
    end
    return t
end

local function BuildPlayersTab(sheet)
    local p = vgui.Create("DPanel", sheet)
    p.Paint = PaintLight
    p:DockPadding(12, 10, 12, 10)

    Lbl(p, L("Selecione jogadores na lista (Ctrl/Shift para vários) e use os botões."), "RL_UI_Text", COL_DARK, 22)

    local row = vgui.Create("DPanel", p)
    row:Dock(TOP)
    row:SetTall(44)
    row:DockMargin(0, 4, 0, 8)
    row.Paint = function() end

    local function RowBtn(text, col, fn)
        local b = Btn(row, text, col)
        b:Dock(LEFT)
        b:SetWide(196)
        b:DockMargin(0, 0, 8, 0)
        b.DoClick = function(s)
            if not s.RLEnabled then return end
            surface.PlaySound("garrysmod/ui_click.wav")
            fn()
        end
        return b
    end

    local lv = vgui.Create("DListView", p)
    lv:SetMultiSelect(true)
    lv:AddColumn(L("Jogador"))
    lv:AddColumn(L("Situação")):SetFixedWidth(160)

    local function WithSelection(act)
        local ids = SelectedUids(lv)
        if #ids == 0 then PushToast(L("Selecione ao menos um jogador na lista."), 3) return end
        SendUids(act, false, ids)
    end

    p.bInvite = RowBtn(L("CONVIDAR SELECIONADOS"), COL_BTN_BLUE, function() WithSelection(A.INVITE) end)
    p.bAll    = RowBtn(L("CONVIDAR TODOS"), COL_BTN_BLUE, function() SendUids(A.INVITE, true) end)
    p.bAdd    = RowBtn(L("ADICIONAR À CORRIDA"), COL_BTN_GREEN, function() WithSelection(A.ADD) end)
    p.bKick   = RowBtn(L("REMOVER DA CORRIDA"), COL_BTN_RED, function() WithSelection(A.KICK) end)

    lv:Dock(FILL)    -- por último, para ocupar o espaço que sobrar

    p.RLRefresh = function()
        local c = RL.Client
        local players = player.GetAll()
        table.sort(players, function(a, b) return string.lower(a:Nick()) < string.lower(b:Nick()) end)

        local racing = {}
        for _, r in ipairs(c.racers) do racing[r.uid] = r end

        local ids, entries = {}, {}
        for i, ply in ipairs(players) do
            local uid = ply:UserID()
            local status = "-"
            if racing[uid] then
                status = racing[uid].dsq and L("Desqualificado") or (racing[uid].dnf and L("Abandonou") or L("Inscrito"))
            elseif c.invited[uid] then status = L("Convidado") end
            ids[i] = uid
            entries[i] = { uid = uid, name = ply:Nick(), status = status }
        end

        local sig = table.concat(ids, ",")
        if sig ~= lv.RLSig then
            lv.RLSig = sig
            lv:Clear()
            lv.RLLines = {}
            for i, e in ipairs(entries) do
                local line = lv:AddLine(e.name, e.status)
                line.RLUid = e.uid
                lv.RLLines[i] = line
            end
        else
            for i, e in ipairs(entries) do
                lv.RLLines[i]:SetColumnText(1, e.name)
                lv.RLLines[i]:SetColumnText(2, e.status)
            end
        end

        local lobby = c.phase == S.LOBBY
        p.bInvite.RLEnabled, p.bAll.RLEnabled, p.bAdd.RLEnabled = lobby, lobby, lobby
        p.bKick.RLEnabled = c.phase ~= S.FINISHED
    end

    return p, L("Participantes"), "icon16/group.png"
end

-- ------------------------------------------------------------------ aba: Pista (admin)
local cpNamesLang, cpNamesTxt
local function CpName(i)                               -- (traduzido na hora de usar: o idioma pode mudar com o jogo aberto)
    if cpNamesLang ~= RL.CurLang then
        cpNamesLang = RL.CurLang
        cpNamesTxt = { L("CP1  -  Largada / Chegada"), L("CP2  -  Intermediário"), L("CP3  -  Intermediário"), L("CP4  -  Intermediário") }
    end
    return cpNamesTxt[i]
end

local function BuildTrackTab(sheet)
    local p = vgui.Create("DPanel", sheet)
    p.Paint = PaintLight
    p:DockPadding(14, 12, 14, 12)

    local info = Lbl(p, L("COMO USAR: pegue a ferramenta, fique atrás da linha olhando no sentido da corrida e clique numa borda da pista (ponto 1) e depois na outra (ponto 2). A largura é a distância entre os pontos. O primeiro checkpoint vira CP1 (largada/chegada), o seguinte CP2, e assim por diante (sempre o primeiro número livre). ") ..
        L("Os portais ficam invisíveis durante a corrida."), "RL_UI_Text", COL_DARK, 80)
    info:SetWrap(true)

    p.bTool = Btn(p, L("PEGAR FERRAMENTA DE CHECKPOINT"), COL_BTN_BLUE)
    p.bTool:Dock(TOP)
    p.bTool:SetTall(40)
    p.bTool:DockMargin(0, 4, 0, 4)
    p.bTool.DoClick = function(s)
        if not s.RLEnabled then return end
        surface.PlaySound("garrysmod/ui_click.wav")
        RL.SendAction(A.GIVETOOL)
        if IsValid(RL.Menu) then RL.Menu:Close() end      -- fecha o menu para você poder clicar na pista
    end

    p.sH = Slider(p, L("Altura padrão do portal (unidades)"), 100, 2000, RL.cvGateHeight:GetInt(), function()
        if p.RLUpdating then return end
        p.RLLastEdit = CurTime()
        timer.Create("RL_GateH", 0.4, 1, function()
            if not IsValid(p) then return end
            net.Start("RL_Action")
            net.WriteUInt(A.GATEH, 5)
            net.WriteUInt(math.Clamp(math.floor(p.sH:GetValue() + 0.5), 100, 2000), 12)
            net.SendToServer()
        end)
    end)
    Lbl(p, "", "RL_UI_Text", COL_DARK, 6)

    p.rows = {}
    for i = 1, RL.MaxCP do
        local row = vgui.Create("DPanel", p)
        row:Dock(TOP)
        row:SetTall(38)
        row:DockMargin(0, 4, 0, 0)
        row.Paint = function(s, w, h) draw.RoundedBox(6, 0, 0, w, h, Color(250, 250, 252)) end

        local name = vgui.Create("DLabel", row)
        name:Dock(LEFT)
        name:SetWide(230)
        name:DockMargin(10, 0, 0, 0)
        name:SetFont("RL_UI_Head")
        name:SetTextColor(COL_DARK)
        name:SetText(CpName(i))

        local status = vgui.Create("DLabel", row)
        status:Dock(LEFT)
        status:SetWide(130)
        status:SetFont("RL_UI_Text")

        local bFlip = Btn(row, L("INVERTER SENTIDO"), COL_BTN_GREY)
        bFlip:Dock(LEFT)
        bFlip:SetWide(160)
        bFlip:DockMargin(0, 4, 8, 4)
        bFlip.DoClick = function(s)
            if not s.RLEnabled then return end
            surface.PlaySound("garrysmod/ui_click.wav")
            net.Start("RL_Action")
            net.WriteUInt(A.FLIPCP, 5)
            net.WriteUInt(i, 3)
            net.SendToServer()
        end

        local bDel = Btn(row, L("APAGAR"), COL_BTN_RED)
        bDel:Dock(LEFT)
        bDel:SetWide(110)
        bDel:DockMargin(0, 4, 0, 4)
        bDel.DoClick = function(s)
            if not s.RLEnabled then return end
            surface.PlaySound("garrysmod/ui_click.wav")
            net.Start("RL_Action")
            net.WriteUInt(A.DELCP, 5)
            net.WriteUInt(i, 3)
            net.SendToServer()
        end

        p.rows[i] = { status = status, flip = bFlip, del = bDel }
    end

    p.bClearAll = Btn(p, L("APAGAR TODOS OS CHECKPOINTS"), COL_BTN_RED)
    p.bClearAll:Dock(TOP)
    p.bClearAll:SetTall(34)
    p.bClearAll:DockMargin(0, 14, 0, 0)
    p.bClearAll.DoClick = function(s)
        if not s.RLEnabled then return end
        Derma_Query(L("Apagar TODOS os checkpoints desta pista?"), L("Liga de Corrida"),
            L("Apagar"), function() RL.SendAction(A.CLEARCPS) end, L("Cancelar"), function() end)
    end

    local bRec = Btn(p, L("APAGAR RECORDE DA PISTA"), COL_BTN_GREY)
    bRec:Dock(TOP)
    bRec:SetTall(34)
    bRec:DockMargin(0, 8, 0, 0)
    bRec.RLAction = A.CLEARREC

    p.RLRefresh = function()
        local c = RL.Client
        local editable = c.phase == S.LOBBY or c.phase == S.FINISHED
        local gates = RL.GetGates()

        for i, r in ipairs(p.rows) do
            local has = bit.band(c.cpMask, bit.lshift(1, i - 1)) ~= 0
            local g = gates[i]
            local txt = L("não definido")
            if has then
                txt = IsValid(g) and string.format("%d x %d", math.floor(g:GetGateWidth() + 0.5), math.floor(g:GetGateHeight() + 0.5)) or L("definido")
            end
            r.status:SetText(txt)
            r.status:SetTextColor(has and Color(30, 140, 70) or COL_BAD_D)
            r.flip.RLEnabled = editable and has
            r.del.RLEnabled  = editable and has
        end
        p.bTool.RLEnabled = editable
        p.bClearAll.RLEnabled  = editable and c.cpMask ~= 0

        if CurTime() - (p.RLLastEdit or 0) > 1.5 then
            p.RLUpdating = true
            local cur = RL.cvGateHeight:GetInt()
            if math.floor(p.sH:GetValue() + 0.5) ~= cur then p.sH:SetValue(cur) end
            p.RLUpdating = false
        end
    end

    return p, L("Pista"), "icon16/map.png"
end

-- ------------------------------------------------------------------ aba: Bandeira e Punições (admin)
local PK = RL.PenKind

-- limita o tamanho de um campo de texto (o servidor também confere)
local function LimitEntry(entry, n)
    entry.AllowInput = function(self)
        local v = self:GetValue()
        return (utf8.len(v) or #v) >= n
    end
end

local function StewardStatus(c, r)
    if r.dsq then return L("Desqualificado") end
    if r.dnf then return L("Abandonou") end
    if r.finished then return L("Finalizou") end
    if c.phase == S.RACING then return L("Em corrida") end
    return "-"
end

local function StewardPens(r)
    local t = PenText(r)
    if r.dsq then t = (t ~= "" and (t .. "  ") or "") .. "DSQ" end
    return t ~= "" and t or "-"
end

local function BuildStewardTab(sheet)
    local p = vgui.Create("DPanel", sheet)
    p.Paint = PaintLight
    p:DockPadding(14, 12, 14, 12)
    p.kind = PK.TIME

    local function Row(h)
        local row = vgui.Create("DPanel", p)
        row:Dock(TOP)
        row:SetTall(h)
        row:DockMargin(0, 4, 0, 0)
        row.Paint = function() end
        return row
    end

    -- ---------------------------------------------------------- bandeira amarela
    Lbl(p, L("Bandeira amarela"), "RL_UI_Head", COL_DARK, 24)
    p.lblFlag = Lbl(p, "", "RL_UI_Text", COL_DARK, 22)

    local rowF = Row(38)
    p.bGreen = Btn(rowF, L("BANDEIRA VERDE"), COL_BTN_GREEN)
    p.bGreen:Dock(RIGHT)
    p.bGreen:SetWide(180)
    p.bGreen:DockMargin(8, 0, 0, 0)
    p.bYellow = Btn(rowF, L("ACIONAR AMARELA"), COL_BTN_AMBER)
    p.bYellow:Dock(RIGHT)
    p.bYellow:SetWide(200)
    p.bYellow:DockMargin(8, 0, 0, 0)
    p.txtFlag = vgui.Create("DTextEntry", rowF)
    p.txtFlag:Dock(FILL)
    p.txtFlag:SetFont("RL_UI_Text")
    p.txtFlag:SetPlaceholderText(L("Motivo (opcional)  -  ex.: acidente na curva 3"))
    LimitEntry(p.txtFlag, 48)

    local function SendYellow(on)
        net.Start("RL_Action")
        net.WriteUInt(A.YELLOW, 5)
        net.WriteBool(on)
        net.WriteString(on and p.txtFlag:GetValue() or "")
        net.SendToServer()
    end
    p.bYellow.DoClick = function(s)
        if not s.RLEnabled then return end
        surface.PlaySound("garrysmod/ui_click.wav")
        SendYellow(true)
    end
    p.bGreen.DoClick = function(s)
        if not s.RLEnabled then return end
        surface.PlaySound("garrysmod/ui_click.wav")
        SendYellow(false)
    end

    Lbl(p, L("Pelo chat (somente admin):   !amarela [motivo]     e     !verde"), "RL_UI_Text", COL_DIM, 20)

    -- ---------------------------------------------------------- punições
    Lbl(p, "", "RL_UI_Text", COL_DARK, 6)
    Lbl(p, L("Punições"), "RL_UI_Head", COL_DARK, 24)
    Lbl(p, L("Selecione o piloto, escolha o tipo e aplique. Vale durante e depois da corrida."),
        "RL_UI_Text", COL_DIM, 20)

    local rowK = Row(32)
    p.cbKind = vgui.Create("DComboBox", rowK)
    p.cbKind:Dock(LEFT)
    p.cbKind:SetWide(340)
    if p.cbKind.SetSortItems then p.cbKind:SetSortItems(false) end
    p.cbKind:AddChoice(L("Tempo  -  soma segundos ao tempo final"), PK.TIME)
    p.cbKind:AddChoice(L("Posição  -  perde posições na classificação"), PK.POS)
    p.cbKind:AddChoice(L("Drive-through  -  passar pelo pitlane sem parar"), PK.DT)
    p.cbKind:AddChoice(L("Desqualificar  -  fora da corrida (DSQ)"), PK.DSQ)
    p.cbKind:ChooseOptionID(1)

    p.num = vgui.Create("DNumberWang", rowK)
    p.num:Dock(LEFT)
    p.num:SetWide(80)
    p.num:DockMargin(8, 0, 0, 0)
    p.num:SetDecimals(0)
    p.num:SetMin(1)

    p.lblUnit = vgui.Create("DLabel", rowK)
    p.lblUnit:Dock(FILL)
    p.lblUnit:DockMargin(10, 0, 0, 0)
    p.lblUnit:SetFont("RL_UI_Text")
    p.lblUnit:SetTextColor(COL_DARK)

    local function ApplyKind(kind)
        p.kind = kind
        if kind == PK.TIME then
            p.num:SetMax(RL.MaxPenSeconds)
            p.num:SetValue(10)
            p.lblUnit:SetText(L("segundo(s)"))
        elseif kind == PK.POS then
            p.num:SetMax(RL.MaxPenPositions)
            p.num:SetValue(3)
            p.lblUnit:SetText(L("posição(ões)"))
        elseif kind == PK.DT then
            p.lblUnit:SetText(L("passa pelo pitlane sem parar; sem pit stop até cumprir"))
        else
            p.lblUnit:SetText(L("o piloto vai para o fim da classificação"))
        end
        p.num:SetEnabled(kind == PK.TIME or kind == PK.POS)
    end
    ApplyKind(PK.TIME)
    p.cbKind.OnSelect = function(_, _, _, data) ApplyKind(data) end

    local rowR = Row(38)
    p.bClear = Btn(rowR, L("REMOVER PUNIÇÕES"), COL_BTN_GREY)
    p.bClear:Dock(RIGHT)
    p.bClear:SetWide(190)
    p.bClear:DockMargin(8, 0, 0, 0)
    p.bApply = Btn(rowR, L("APLICAR PUNIÇÃO"), COL_BTN_RED)
    p.bApply:Dock(RIGHT)
    p.bApply:SetWide(190)
    p.bApply:DockMargin(8, 0, 0, 0)
    p.txtReason = vgui.Create("DTextEntry", rowR)
    p.txtReason:Dock(FILL)
    p.txtReason:SetFont("RL_UI_Text")
    p.txtReason:SetPlaceholderText(L("Motivo (opcional)  -  ex.: cortou o caminho"))
    LimitEntry(p.txtReason, 60)

    local lv = vgui.Create("DListView", p)
    lv:Dock(FILL)
    lv:DockMargin(0, 8, 0, 0)
    lv:SetMultiSelect(false)
    lv:AddColumn("#"):SetFixedWidth(40)
    lv:AddColumn(L("Piloto"))
    lv:AddColumn(L("Situação")):SetFixedWidth(130)
    lv:AddColumn(L("Punições")):SetFixedWidth(190)

    local function SelectedLine()
        local line = lv:GetSelected()[1]
        if line and line.RLUid then return line end
    end

    p.bApply.DoClick = function(s)
        if not s.RLEnabled then return end
        local line = SelectedLine()
        if not line then PushToast(L("Selecione um piloto na lista."), 3) return end
        surface.PlaySound("garrysmod/ui_click.wav")

        local uid, name, kind = line.RLUid, line:GetColumnText(2), p.kind
        if kind == PK.TIME and ByBest(RL.Client) then
            PushToast(L("Punição de tempo só vale na corrida. Use posição ou desqualificação."), 3)
            return
        end
        if kind == PK.DT and ByBest(RL.Client) then
            PushToast(L("Drive-through só vale na corrida. Use posição ou desqualificação."), 3)
            return
        end
        local value  = (kind == PK.DSQ or kind == PK.DT) and 0 or math.Clamp(math.floor(p.num:GetValue() + 0.5), 1, 1023)
        local reason = p.txtReason:GetValue()

        local function Send()
            net.Start("RL_Action")
            net.WriteUInt(A.PENALTY, 5)
            net.WriteUInt(uid, 32)
            net.WriteUInt(kind, 3)
            net.WriteUInt(value, 10)
            net.WriteString(reason)
            net.SendToServer()
        end

        if kind == PK.DSQ then
            Derma_Query(L("Desqualificar %s %s?", name, RL.SessionTxt(RL.Client.session, "of")), L("Liga de Corrida"),
                L("Desqualificar"), Send, L("Cancelar"), function() end)
        else
            Send()
        end
    end

    p.bClear.DoClick = function(s)
        if not s.RLEnabled then return end
        local line = SelectedLine()
        if not line then PushToast(L("Selecione um piloto na lista."), 3) return end
        surface.PlaySound("garrysmod/ui_click.wav")
        net.Start("RL_Action")
        net.WriteUInt(A.CLEARPEN, 5)
        net.WriteUInt(line.RLUid, 32)
        net.SendToServer()
    end

    p.RLRefresh = function()
        local c = RL.Client
        local racing = c.phase == S.RACING
        local penOk  = racing or c.phase == S.FINISHED

        -- estado da bandeira
        if racing and c.yellow then
            p.lblFlag:SetText(L("AMARELA ATIVA há %s", Clock(CurTime() - c.yellowAt)) ..
                ((c.yellowReason ~= "") and ("  -  " .. c.yellowReason) or ""))
            p.lblFlag:SetTextColor(Color(176, 112, 0))
        elseif racing then
            p.lblFlag:SetText(L("Pista livre (bandeira verde)."))
            p.lblFlag:SetTextColor(Color(30, 140, 70))
        else
            p.lblFlag:SetText(L("Disponível apenas durante a corrida."))
            p.lblFlag:SetTextColor(COL_DIM)
        end
        p.bYellow.RLEnabled = racing and not c.yellow
        p.bGreen.RLEnabled  = racing and c.yellow
        p.bApply.RLEnabled  = penOk
        p.bClear.RLEnabled  = penOk

        -- lista de pilotos, em ordem alfabética (estável: a seleção não se perde quando alguém ultrapassa)
        local entries = {}
        for _, r in ipairs(c.racers) do entries[#entries + 1] = r end
        table.sort(entries, function(a, b)
            local na, nb = string.lower(a.name), string.lower(b.name)
            if na ~= nb then return na < nb end
            return a.uid < b.uid
        end)

        local ids = {}
        for i, r in ipairs(entries) do ids[i] = r.uid end
        local sig = table.concat(ids, ",")

        if sig ~= lv.RLSig then
            local sel = lv:GetSelected()[1]
            local selUid = sel and sel.RLUid
            lv.RLSig = sig
            lv:Clear()
            lv.RLLines = {}
            for i, r in ipairs(entries) do
                local line = lv:AddLine("", r.name, "", "")
                line.RLUid = r.uid
                lv.RLLines[i] = line
                if r.uid == selUid then lv:SelectItem(line) end
            end
        end

        for i, r in ipairs(entries) do
            local line = lv.RLLines[i]
            if line then
                line:SetColumnText(1, (c.phase == S.LOBBY) and "-" or tostring(r.pos))
                line:SetColumnText(2, r.name)
                line:SetColumnText(3, StewardStatus(c, r))
                line:SetColumnText(4, StewardPens(r))
            end
        end
    end

    return p, L("Bandeira e Punições"), "icon16/flag_yellow.png"
end

-- ------------------------------------------------------------------ aba: Placar (admin) - logo e números
local function TabRow(parent, h)
    local row = vgui.Create("DPanel", parent)
    row:Dock(TOP)
    row:SetTall(h)
    row:DockMargin(0, 4, 0, 0)
    row.Paint = function() end
    return row
end

-- Seletor do estilo do placar (preferência de cada jogador). Aparece nesta aba e em Opções.
local function StyleCombo(parent)
    local cb = vgui.Create("DComboBox", parent)
    cb:Dock(TOP)
    cb:SetTall(28)
    cb:DockMargin(0, 4, 0, 0)
    if cb.SetSortItems then cb:SetSortItems(false) end
    cb:AddChoice(L("Básico  -  classificação compacta"), 0)
    cb:AddChoice(L("Stock Car  -  torre de cronometragem com logo, sigla e número"), 1)
    cb:AddChoice(L("Stock Antiga  -  faixa de posições no topo, da esquerda para a direita"), 2)
    local function IdOf(style) return math.Clamp(style, 0, 2) + 1 end        -- estilo 0/1/2 -> posição na lista (1/2/3)
    cb.RLSel = IdOf(cvStyle:GetInt())
    cb:ChooseOptionID(cb.RLSel)
    cb.OnSelect = function(self, _, _, data)
        self.RLSel = IdOf(data)
        if not self.RLBusy then cvStyle:SetInt(data) end
    end
    cb.RLSync = function(self)                     -- mantém as duas caixas iguais quando uma delas muda
        local want = IdOf(cvStyle:GetInt())
        if self.RLSel ~= want then
            self.RLBusy = true
            self:ChooseOptionID(want)
            self.RLBusy = false
        end
    end
    return cb
end

-- menor número livre entre os jogadores conectados (sugestão ao selecionar alguém sem número)
local function NextFreeNumber(players)
    local used = {}
    for _, pl in ipairs(players) do
        local n = pl:GetNWInt("rl_num", -1)
        if n >= 0 then used[n] = true end
    end
    for n = 1, RL.MaxCarNumber do
        if not used[n] then return n end
    end
    return 0
end

local function BuildScoreTab(sheet)
    local p = vgui.Create("DPanel", sheet)
    p.Paint = PaintLight
    p:DockPadding(14, 12, 14, 12)

    -- ---------------------------------------------------------- estilo
    Lbl(p, L("Estilo do placar  (preferência só sua)"), "RL_UI_Head", COL_DARK, 24)
    local cbStyle = StyleCombo(p)

    -- ---------------------------------------------------------- logo
    Lbl(p, "", "RL_UI_Text", COL_DARK, 6)
    Lbl(p, L("Logo do placar Stock Car  (vale para todos)"), "RL_UI_Head", COL_DARK, 24)
    Lbl(p, L("Link https:// de uma imagem PNG ou JPG. Vazio = usa materials/race_league/logo.png, se existir."),
        "RL_UI_Text", COL_DIM, 20)

    local rowL = TabRow(p, 36)
    local bLogoClr = Btn(rowL, L("REMOVER"), COL_BTN_GREY)
    bLogoClr:Dock(RIGHT)
    bLogoClr:SetWide(120)
    bLogoClr:DockMargin(8, 0, 0, 0)
    local bLogoSet = Btn(rowL, L("APLICAR LOGO"), COL_BTN_BLUE)
    bLogoSet:Dock(RIGHT)
    bLogoSet:SetWide(160)
    bLogoSet:DockMargin(8, 0, 0, 0)
    p.txtLogo = vgui.Create("DTextEntry", rowL)
    p.txtLogo:Dock(FILL)
    p.txtLogo:SetFont("RL_UI_Text")
    p.txtLogo:SetPlaceholderText("https://exemplo.com/logo.png")
    p.txtLogo:SetValue(RL.cvLogo:GetString())
    LimitEntry(p.txtLogo, 240)

    local function SendLogo(src)
        net.Start("RL_Action")
        net.WriteUInt(A.SETLOGO, 5)
        net.WriteString(src)
        net.SendToServer()
    end
    bLogoSet.DoClick = function()
        surface.PlaySound("garrysmod/ui_click.wav")
        SendLogo(p.txtLogo:GetValue())
    end
    bLogoClr.DoClick = function()
        surface.PlaySound("garrysmod/ui_click.wav")
        p.txtLogo:SetValue("")
        SendLogo("")
    end

    -- pré-visualização: o mesmo cabeçalho que aparece na torre
    local prev = vgui.Create("DPanel", p)
    prev:Dock(TOP)
    prev:SetTall(56)
    prev:DockMargin(0, 8, 0, 0)
    prev.Paint = function(s2, w, h)
        PollLogo()
        local bw = math.min(w, 340)
        local bx = math.floor((w - bw) / 2)
        draw.RoundedBox(6, bx, 0, bw, h, COL_TW_HEAD)
        if not DrawLogoFit(bx, 0, bw, h) then
            draw.SimpleText(L("LIGA DE CORRIDA"), "RL_UI_Head", w / 2, h / 2, COL_ACC, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
        end
    end

    p.lblLogo = Lbl(p, "", "RL_UI_Text", COL_DARK, 22)
    p.lblLogo:DockMargin(0, 4, 0, 0)

    -- ---------------------------------------------------------- números dos pilotos
    Lbl(p, "", "RL_UI_Text", COL_DARK, 6)
    Lbl(p, L("Números dos pilotos"), "RL_UI_Head", COL_DARK, 24)
    Lbl(p, L("Selecione o jogador, defina o número (0-999) e a sigla de 3 letras (vazia = automática)."),
        "RL_UI_Text", COL_DIM, 20)

    local rowN = TabRow(p, 34)
    local function SmallLbl(text, wide, left)
        local l = vgui.Create("DLabel", rowN)
        l:Dock(LEFT)
        l:SetWide(wide)
        l:DockMargin(left or 0, 0, 0, 0)
        l:SetFont("RL_UI_Text")
        l:SetTextColor(COL_DARK)
        l:SetText(text)
    end
    SmallLbl(L("Nº"), 26)
    p.num = vgui.Create("DNumberWang", rowN)
    p.num:Dock(LEFT)
    p.num:SetWide(80)
    p.num:SetDecimals(0)
    p.num:SetMin(0)
    p.num:SetMax(RL.MaxCarNumber)
    p.num:SetValue(1)
    SmallLbl(L("Sigla"), 48, 14)
    p.tag = vgui.Create("DTextEntry", rowN)
    p.tag:Dock(LEFT)
    p.tag:SetWide(70)
    p.tag:SetFont("RL_UI_Text")
    p.tag:SetPlaceholderText(L("auto"))
    LimitEntry(p.tag, 3)

    local bClr = Btn(rowN, L("LIMPAR"), COL_BTN_GREY)
    bClr:Dock(RIGHT)
    bClr:SetWide(110)
    bClr:DockMargin(8, 0, 0, 0)
    local bSet = Btn(rowN, L("DEFINIR"), COL_BTN_GREEN)
    bSet:Dock(RIGHT)
    bSet:SetWide(140)
    bSet:DockMargin(8, 0, 0, 0)

    local lv = vgui.Create("DListView", p)
    lv:Dock(FILL)
    lv:DockMargin(0, 8, 0, 0)
    lv:SetMultiSelect(false)
    lv:AddColumn(L("Jogador"))
    lv:AddColumn(L("Nº")):SetFixedWidth(70)
    lv:AddColumn(L("Sigla")):SetFixedWidth(130)

    lv.OnRowSelected = function(_, _, line)        -- carrega os valores atuais do jogador nos campos
        p.num:SetValue(line.RLNum or line.RLSuggest or 0)
        p.tag:SetValue(line.RLCustom or "")
    end

    local function SendDriver(set)
        local line = lv:GetSelected()[1]
        if not (line and line.RLUid) then
            PushToast(L("Selecione um jogador na lista."), 3)
            return
        end
        surface.PlaySound("garrysmod/ui_click.wav")
        net.Start("RL_Action")
        net.WriteUInt(A.SETDRIVER, 5)
        net.WriteUInt(line.RLUid, 32)
        net.WriteBool(set)
        net.WriteUInt(set and math.Clamp(math.floor(p.num:GetValue() + 0.5), 0, RL.MaxCarNumber) or 0, 10)
        net.WriteString(set and p.tag:GetValue() or "")
        net.SendToServer()
    end
    bSet.DoClick = function() SendDriver(true) end
    bClr.DoClick = function() SendDriver(false) end

    p.RLRefresh = function()
        cbStyle:RLSync()

        -- estado da logo (como este cliente a enxerga)
        if logo.state == "ok" then
            p.lblLogo:SetText(L("Logo carregada."))
            p.lblLogo:SetTextColor(Color(30, 140, 70))
        elseif logo.state == "loading" then
            p.lblLogo:SetText(L("Baixando a imagem..."))
            p.lblLogo:SetTextColor(COL_DARK)
        elseif logo.state == "error" then
            p.lblLogo:SetText(L("Erro: %s", logo.msg))
            p.lblLogo:SetTextColor(COL_BAD_D)
        else
            p.lblLogo:SetText(L("Nenhuma logo definida: o placar mostra o texto LIGA DE CORRIDA."))
            p.lblLogo:SetTextColor(Color(110, 115, 128))
        end

        -- lista de jogadores conectados, em ordem alfabética
        local players = player.GetAll()
        table.sort(players, function(a, b) return string.lower(a:Nick()) < string.lower(b:Nick()) end)

        local ids = {}
        for i, pl in ipairs(players) do ids[i] = pl:UserID() end
        local sig = table.concat(ids, ",")

        if sig ~= lv.RLSig then
            local sel = lv:GetSelected()[1]
            local selUid = sel and sel.RLUid
            lv.RLSig = sig
            lv:Clear()
            lv.RLLines = {}
            for i, pl in ipairs(players) do
                local line = lv:AddLine(pl:Nick(), "", "")
                line.RLUid = pl:UserID()
                lv.RLLines[i] = line
                if line.RLUid == selUid then lv:SelectItem(line) end
            end
        end

        local free = NextFreeNumber(players)
        for i, pl in ipairs(players) do
            local line = lv.RLLines[i]
            if line then
                local n      = pl:GetNWInt("rl_num", -1)
                local custom = pl:GetNWString("rl_tag", "")
                line.RLNum     = (n >= 0) and n or nil
                line.RLCustom  = (custom ~= "") and custom or nil
                line.RLSuggest = free
                line:SetColumnText(1, pl:Nick())
                line:SetColumnText(2, (n >= 0) and tostring(n) or "-")
                line:SetColumnText(3, (custom ~= "") and custom or (defTag[pl:Nick()] .. "  " .. L("(auto)")))
            end
        end
    end

    return p, L("Placar"), "icon16/application_view_list.png"
end

-- ------------------------------------------------------------------ aba: Opções (todos)
local function BuildOptionsTab(sheet)
    local panel = vgui.Create("DPanel", sheet)
    panel.Paint = PaintLight
    panel:DockPadding(14, 12, 14, 12)

    -- a aba é mais comprida que a janela: tudo fica dentro de um painel com barra de rolagem lateral
    local scroll = vgui.Create("DScrollPanel", panel)
    scroll:Dock(FILL)
    local p = scroll:GetCanvas()

    -- idioma: o título é bilíngue de propósito (quem estiver no idioma errado precisa achar esta opção)
    Lbl(p, "Language / Idioma", "RL_UI_Head", COL_DARK, 24)
    if RL.AddLangRow then RL.AddLangRow(p) end
    Lbl(p, "", "RL_UI_Text", COL_DARK, 12)

    Lbl(p, L("Interface"), "RL_UI_Head", COL_DARK, 24)

    local function CvarCheck(text, cvar)
        local c = vgui.Create("DCheckBoxLabel", p)
        c:Dock(TOP)
        c:SetTall(22)
        c:DockMargin(0, 8, 0, 0)
        c:SetText(text)
        c:SetTextColor(COL_DARK)
        c:SetConVar(cvar)
        return c
    end
    CvarCheck(L("Mostrar a classificação no canto da tela durante a corrida"), "rl_hud_standings")
    CvarCheck(L("Mostrar o HUD da corrida mesmo sem estar inscrito (espectador)"), "rl_hud_all")
    CvarCheck(L("Abrir este menu automaticamente quando eu receber um convite"), "rl_invite_automenu")
    CvarCheck(L("Aviso de bandeira amarela embaixo da tela (desmarcado: canto superior esquerdo)"), "rl_flag_pos")

    Lbl(p, "", "RL_UI_Text", COL_DARK, 8)
    Lbl(p, L("Estilo do placar"), "RL_UI_Head", COL_DARK, 24)
    p.cbStyle = StyleCombo(p)

    Lbl(p, "", "RL_UI_Text", COL_DARK, 12)
    Lbl(p, L("Tecla para abrir/fechar este menu (clique e aperte a tecla; ESC cancela)"), "RL_UI_Head", COL_DARK, 24)
    local binder = vgui.Create("DBinder", p)
    binder:Dock(TOP)
    binder:SetTall(32)
    binder:SetValue(cvMenuKey:GetInt())
    binder.OnChange = function(_, num) RunConsoleCommand("rl_menu_key", tostring(num)) end

    Lbl(p, "", "RL_UI_Text", COL_DARK, 12)
    Lbl(p, L("Tecla do menu de pit  (padrão: M; clique e aperte a tecla; ESC cancela)"), "RL_UI_Head", COL_DARK, 24)
    local pitBinder = vgui.Create("DBinder", p)
    pitBinder:Dock(TOP)
    pitBinder:SetTall(32)
    pitBinder:SetValue(RL.cvPitKey:GetInt())
    pitBinder.OnChange = function(_, num) RunConsoleCommand("rl_pit_key", tostring(num)) end

    Lbl(p, "", "RL_UI_Text", COL_DARK, 12)
    Lbl(p, L("Tecla do Push to Pass  (padrão: P; clique e aperte a tecla; ESC cancela)"), "RL_UI_Head", COL_DARK, 24)
    local p2pBinder = vgui.Create("DBinder", p)
    p2pBinder:Dock(TOP)
    p2pBinder:SetTall(32)
    p2pBinder:SetValue(RL.cvP2PKey:GetInt())
    p2pBinder.OnChange = function(_, num) RunConsoleCommand("rl_p2p_key", tostring(num)) end

    Lbl(p, "", "RL_UI_Text", COL_DARK, 12)
    local tip = Lbl(p, L("Você também pode abrir o menu digitando !corrida no chat, ou  rl_menu  no console. Atalhos: !entrar, !sair. O menu de pit abre com a tecla acima, com !pit no chat ou com  rl_pit_menu  no console. O Push to Pass também liga com  bind <tecla> rl_p2p  no console."), "RL_UI_Text", COL_DIM, 60)
    tip:SetWrap(true)

    panel.RLRefresh = function() p.cbStyle:RLSync() end
    return panel, L("Opções"), "icon16/user.png"
end

-- ------------------------------------------------------------------ ajudantes compartilhados com cl_pit.lua
RL.UI = {
    Lbl = Lbl, Btn = Btn, SetBtn = SetBtn, Check = Check, Slider = Slider, TabRow = TabRow, PaintLight = PaintLight,
    PushToast = PushToast, Clock = Clock, Trunc = Trunc, FitText = FitText, Shade = Shade, LimitEntry = LimitEntry,
    DrawRect = DrawRect, DrawArrow = DrawArrow, DrawLabel = DrawLabel,
    COL_BG = COL_BG, COL_ACC = COL_ACC, COL_TXT = COL_TXT, COL_DIM = COL_DIM, COL_GOOD = COL_GOOD, COL_BAD = COL_BAD,
    COL_DARK = COL_DARK, COL_BAD_D = COL_BAD_D, COL_BTN_GREEN = COL_BTN_GREEN, COL_BTN_RED = COL_BTN_RED,
    COL_BTN_GREY = COL_BTN_GREY, COL_BTN_AMBER = COL_BTN_AMBER, COL_BTN_BLUE = COL_BTN_BLUE,
}

-- ------------------------------------------------------------------ janela principal
function RL.OpenMenu(selectOptions)
    if IsValid(RL.Menu) then
        RL.Menu:MakePopup()
        RL.Menu:RLRefresh()
        return
    end

    local lp = LocalPlayer()
    local isAdmin = IsValid(lp) and lp:IsAdmin()

    local frame = vgui.Create("DFrame")
    RL.Menu = frame
    frame:SetSize(math.min(ScrW() - 40, 860), math.min(ScrH() - 40, 640))
    frame:Center()
    frame:SetTitle("")
    frame:SetDraggable(true)
    frame:ShowCloseButton(true)
    frame:MakePopup()
    frame.Paint = function(s, w, h)
        draw.RoundedBox(8, 0, 0, w, h, Color(24, 28, 36))
        draw.RoundedBoxEx(8, 0, 0, w, 28, COL_ACC, true, true, false, false)
        draw.SimpleText(L("LIGA DE CORRIDA"), "RL_UI_Head", 12, 14, Color(20, 20, 20), TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
    end

    local sheet = vgui.Create("DPropertySheet", frame)
    sheet:Dock(FILL)
    sheet:DockMargin(0, 4, 0, 0)

    local tabs = {}
    local function Add(builder)
        local panel, title, icon = builder(sheet)
        sheet:AddSheet(title, panel, icon)
        tabs[#tabs + 1] = panel
    end

    Add(BuildRaceTab)
    if isAdmin then
        Add(BuildConfigTab)
        Add(BuildPlayersTab)
        Add(BuildStewardTab)
        Add(BuildScoreTab)
        Add(BuildTrackTab)
        if RL.BuildPitTab then                 -- abas do pit (cl_pit.lua)
            Add(RL.BuildPitTab)
            Add(RL.BuildPitCfgTab)
        end
        if RL.BuildP2PTab then Add(RL.BuildP2PTab) end      -- aba do Push to Pass (cl_p2p.lua)
    end
    Add(BuildOptionsTab)

    -- (depois de trocar o idioma, o menu volta já na aba Opções, onde o jogador estava)
    if selectOptions and sheet.GetItems then
        local items = sheet:GetItems()
        local last = items and items[#items]
        if last and last.Tab then sheet:SetActiveTab(last.Tab) end
    end

    frame.RLRefresh = function(self)
        for _, t in ipairs(tabs) do
            if IsValid(t) and t.RLRefresh then t.RLRefresh() end
        end
    end
    frame:RLRefresh()

    -- mantém o menu em dia (contagem regressiva, entidades que chegam depois da sincronização etc.)
    timer.Create("RL_MenuTick", 0.5, 0, function()
        if IsValid(RL.Menu) then RL.Menu:RLRefresh() else timer.Remove("RL_MenuTick") end
    end)
end

concommand.Add("rl_menu", function()
    if IsValid(RL.Menu) then RL.Menu:Close() else RL.OpenMenu() end
end)

-- tecla configurável para abrir/fechar o menu
local keyWas = false
hook.Add("Think", "RL_MenuKey", function()
    local key = cvMenuKey:GetInt()
    if key <= 0 then keyWas = false return end

    local down = input.IsButtonDown(key)
    if down and not keyWas then
        if IsValid(RL.Menu) then
            RL.Menu:Close()
        elseif not gui.IsGameUIVisible() and not vgui.GetKeyboardFocus() then
            RL.OpenMenu()
        end
    end
    keyWas = down
end)
