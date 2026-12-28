-- =====================================================================
--  cl_pit.lua  -  menu de pit (tecla M), HUD dos pneus, pitlane, fileira de pit e abas de admin (cliente)
-- =====================================================================
local S, A = RL.State, RL.Action
local K, I = RL.PitKind, RL.PitItem
local UI   = RL.UI
local L    = RL.L                      -- tradução (veja sh_lang.lua)

-- ------------------------------------------------------------------ fontes
local function MakePitFonts()
    local h = ScrH()
    surface.CreateFont("RL_Pit_Title", { font = "Roboto", size = math.floor(h * 0.026),  weight = 900 })
    surface.CreateFont("RL_Pit_Row",   { font = "Roboto", size = math.floor(h * 0.0205), weight = 700 })
    surface.CreateFont("RL_Pit_Small", { font = "Roboto", size = math.floor(h * 0.0165), weight = 600 })
    surface.CreateFont("RL_Pit_Num",   { font = "Roboto", size = math.floor(h * 0.0175), weight = 800 })
    surface.CreateFont("RL_Pit_Big",   { font = "Roboto", size = math.floor(h * 0.040),  weight = 900 })
end
MakePitFonts()
hook.Add("OnScreenSizeChanged", "RL_PitFonts", MakePitFonts)

local COL_BG, COL_ACC, COL_TXT, COL_DIM = UI.COL_BG, UI.COL_ACC, UI.COL_TXT, UI.COL_DIM
local COL_GOOD, COL_BAD = UI.COL_GOOD, UI.COL_BAD

-- ------------------------------------------------------------------ estado recebido do servidor
local function DefaultPit()
    return {
        tires = { 100, 100, 100, 100 }, plan = 0, inPit = false, hasBox = false, inBox = false, slot = 0, fuelOn = true,
        fuelPct = 100, healthPct = 100, fuelSecs = -1, repairSecs = -1, pits = 0, pitTime = 0,
        penTime = 0, dt = 0, dtLaps = 0, dtRun = false,       -- punição de tempo a cumprir / drive-throughs pendentes
        svc = nil, recvAt = -100,
    }
end
RL.Pit = RL.Pit or DefaultPit()

-- Menu de pit (tecla M): sel = linha selecionada (1..7), plan = o que o jogador marcou (máscara de bits),
-- editAt = quando ele mexeu pela última vez (o servidor não sobrescreve o plano logo depois de uma edição).
RL.PitMenu = RL.PitMenu or { open = false, sel = 1, plan = 0, editAt = -100 }

-- Ordem das vagas da fileira (vaga 1 primeiro): { {key = chave do piloto, name = apelido}, ... }
RL.PitRowOrder = RL.PitRowOrder or {}

net.Receive("RL_PitRow", function()
    local list = {}
    for i = 1, net.ReadUInt(6) do
        list[i] = { key = net.ReadString(), name = net.ReadString() }
    end
    RL.PitRowOrder = list
end)

net.Receive("RL_PitState", function()
    local st = DefaultPit()
    for i = 1, 4 do st.tires[i] = net.ReadUInt(7) end
    st.plan       = net.ReadUInt(7)
    st.inPit      = net.ReadBool()
    st.hasBox     = net.ReadBool()
    st.inBox      = net.ReadBool()
    st.slot       = net.ReadUInt(6)            -- número da vaga do piloto na fileira (0 = sem vaga)
    st.fuelOn     = net.ReadBool()
    st.fuelPct    = net.ReadUInt(7)
    st.healthPct  = net.ReadUInt(7)
    st.fuelSecs   = net.ReadFloat()
    st.repairSecs = net.ReadFloat()
    st.pits       = net.ReadUInt(8)
    st.pitTime    = net.ReadFloat()
    st.penTime    = net.ReadFloat()            -- segundos de punição de tempo que ainda dá para cumprir no pit
    st.dt         = net.ReadUInt(3)            -- drive-throughs pendentes
    st.dtLaps     = net.ReadUInt(4)            -- voltas que restam para o mais antigo (15 = sem prazo)
    st.dtRun      = net.ReadBool()             -- está no meio de uma passagem válida pelo pitlane
    if net.ReadBool() then
        st.svc = { item = net.ReadUInt(3), itemLeft = net.ReadFloat(), left = net.ReadFloat(), total = net.ReadFloat() }
    end
    st.recvAt = CurTime()

    local old = RL.Pit
    RL.Pit = st

    local m = RL.PitMenu
    if CurTime() - m.editAt > 1 then m.plan = st.plan end

    if st.inPit and not old.inPit then surface.PlaySound("buttons/blip2.wav") end
end)

local function Fresh() return CurTime() - RL.Pit.recvAt < 2 end

-- ------------------------------------------------------------------ plano do pit stop (menu M)
local function SendPlan()
    timer.Remove("RL_PitPlanSend")
    net.Start("RL_PitPlan")
    net.WriteUInt(RL.PitMenu.plan, 7)
    net.SendToServer()
end

local function SchedulePlan()
    timer.Create("RL_PitPlanSend", 0.25, 1, SendPlan)       -- agrupa várias teclas seguidas em uma mensagem
end

local function SetItem(i, on)
    local m, st = RL.PitMenu, RL.Pit
    if st.svc then
        UI.PushToast(L("Pit stop em andamento: aguarde terminar."), 3)
        return
    end
    if i == I.FUEL and not st.fuelOn then
        UI.PushToast(L("O combustível está desligado neste servidor (sv_simfphys_fuel 0)."), 3)
        return
    end

    if i == I.PENALTY and on and (st.penTime or 0) <= 0 then
        UI.PushToast(L("Você não tem punição de tempo para cumprir."), 3)
        return
    end
    if on and (st.dt or 0) > 0 then
        UI.PushToast(L("Drive-through pendente: o pit stop fica bloqueado até você passar pelo pitlane sem parar."), 4)
    end

    local b = bit.lshift(1, i - 1)
    local new = on and bit.bor(m.plan, b) or bit.band(m.plan, bit.bnot(b))
    if new == m.plan then return end

    m.plan, m.editAt = new, CurTime()
    surface.PlaySound(on and "buttons/button15.wav" or "buttons/button18.wav")
    SchedulePlan()
end

function RL.PitMenuClose()
    local m = RL.PitMenu
    if not m.open then return end
    m.open = false
    if timer.Exists("RL_PitPlanSend") then SendPlan() end        -- não perde a última alteração
end

function RL.PitMenuToggle()
    local m = RL.PitMenu
    if m.open then
        RL.PitMenuClose()
        return
    end
    if not RL.MyRacer() then
        UI.PushToast(L("Você não está inscrito na corrida (digite !corrida)."), 3)
        return
    end
    if RL.Client.phase == S.FINISHED then
        UI.PushToast(L("A corrida já terminou."), 3)
        return
    end
    m.open = true
    m.plan = RL.Pit.plan
    surface.PlaySound("garrysmod/ui_click.wav")
end

concommand.Add("rl_pit_menu", function() RL.PitMenuToggle() end)
net.Receive("RL_PitOpen", function() RL.PitMenuToggle() end)       -- comando de chat !pit (tratado no servidor)

-- ------------------------------------------------------------------ teclas
local keyWas = {}
local function Edge(key)                       -- true só no instante em que a tecla é apertada
    local down = input.IsButtonDown(key)
    local was = keyWas[key]
    keyWas[key] = down
    return down and not was
end

local function UIBusy()                        -- chat, console, menu do jogo ou qualquer janela com o cursor (menu da corrida, Q, ...)
    local lp = LocalPlayer()
    return gui.IsGameUIVisible() or gui.IsConsoleVisible() or vgui.CursorVisible()
        or (IsValid(lp) and lp:IsTyping())
end
RL.UIBusy = UIBusy                              -- usado também pela tecla do Push to Pass (cl_p2p.lua)

hook.Add("Think", "RL_PitKeys", function()
    local key = RL.cvPitKey:GetInt()
    local toggle = key > 0 and Edge(key)
    local up, down, left, right = Edge(KEY_UP), Edge(KEY_DOWN), Edge(KEY_LEFT), Edge(KEY_RIGHT)
    if UIBusy() then return end

    local m = RL.PitMenu
    if toggle then
        RL.PitMenuToggle()
        return
    end
    if not m.open then return end

    if not RL.MyRacer() or RL.Client.phase == S.FINISHED then
        RL.PitMenuClose()
        return
    end

    if up then
        m.sel = (m.sel - 2) % RL.PitItemCount + 1
        surface.PlaySound("garrysmod/ui_hover.wav")
    elseif down then
        m.sel = m.sel % RL.PitItemCount + 1
        surface.PlaySound("garrysmod/ui_hover.wav")
    elseif right then
        SetItem(m.sel, true)                   -- seta para a direita: ativa
    elseif left then
        SetItem(m.sel, false)                  -- seta para a esquerda: desativa
    end
end)

-- Com o menu aberto, as setas não podem virar a câmera nem mexer no carro.
hook.Add("PlayerBindPress", "RL_PitBlockArrows", function(ply, bind, pressed, code)
    if not RL.PitMenu.open then return end
    if code then
        if code == KEY_UP or code == KEY_DOWN or code == KEY_LEFT or code == KEY_RIGHT then return true end
    elseif bind == "+left" or bind == "+right" then
        return true
    end
end)

-- ------------------------------------------------------------------ desenho: ajudantes
local function DurColor(p)
    if p > 60 then return Color(90, 230, 120) end
    if p > 30 then return Color(255, 196, 0) end
    return Color(255, 90, 80)
end

local function Pulse() return 0.5 + 0.5 * math.sin(CurTime() * 6) end

local function Triangle(x, y, s, col)          -- seta "▶" (a fonte do jogo pode não ter o símbolo)
    draw.NoTexture()
    surface.SetDrawColor(col)
    surface.DrawPoly({ { x = x, y = y - s / 2 }, { x = x + s * 0.8, y = y }, { x = x, y = y + s / 2 } })
end

-- Carro visto de cima, com os 4 pneus coloridos pela durabilidade.
-- tires = { FE, FD, TE, TD } em %; plan = máscara do que será trocado; sel = pneu selecionado (1..4) ou nil.
local function DrawTireDiagram(x, y, w, h, tires, plan, sel)
    local cx = x + w / 2
    local bodyW, bodyH = math.floor(w * 0.34), math.floor(h * 0.86)
    local bx, by = math.floor(cx - bodyW / 2), y + math.floor((h - bodyH) / 2)

    draw.RoundedBox(math.floor(bodyW * 0.3), bx, by, bodyW, bodyH, Color(40, 46, 58, 235))
    draw.RoundedBox(6, bx + math.floor(bodyW * 0.15), by + math.floor(bodyH * 0.32),
        math.floor(bodyW * 0.70), math.floor(bodyH * 0.32), Color(22, 26, 34, 255))
    draw.SimpleText(L("FRENTE"), "RL_Pit_Small", cx, by + 4, COL_DIM, TEXT_ALIGN_CENTER, TEXT_ALIGN_TOP)

    local tw, th = math.floor(w * 0.22), math.floor(h * 0.32)
    local gap = 4
    local pos = {
        { bx - tw - gap,        by + math.floor(bodyH * 0.05) },
        { bx + bodyW + gap,     by + math.floor(bodyH * 0.05) },
        { bx - tw - gap,        by + math.floor(bodyH * 0.63) },
        { bx + bodyW + gap,     by + math.floor(bodyH * 0.63) },
    }

    for i = 1, 4 do
        local tx, ty = pos[i][1], pos[i][2]
        local pct = tires[i] or 100

        draw.RoundedBox(6, tx, ty, tw, th, Color(18, 20, 26, 240))
        local fh = math.floor((th - 4) * pct / 100)
        if fh > 0 then
            local col = DurColor(pct)
            surface.SetDrawColor(col.r, col.g, col.b, 255)
            surface.DrawRect(tx + 2, ty + th - 2 - fh, tw - 4, fh)
        end
        draw.SimpleTextOutlined(pct .. "%", "RL_Pit_Num", tx + tw / 2, ty + th / 2, Color(255, 255, 255),
            TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER, 1, Color(0, 0, 0, 230))

        if plan and bit.band(plan, bit.lshift(1, i - 1)) ~= 0 then       -- vai trocar: contorno verde
            surface.SetDrawColor(90, 230, 120, 255)
            surface.DrawOutlinedRect(tx - 2, ty - 2, tw + 4, th + 4, 3)
        end
        if sel == i then                                                  -- selecionado: contorno branco pulsando
            surface.SetDrawColor(255, 255, 255, math.floor(120 + 135 * Pulse()))
            surface.DrawOutlinedRect(tx - 5, ty - 5, tw + 10, th + 10, 2)
        end
    end
end

local function DrawBar(x, y, w, h, frac, col, label, value)
    draw.RoundedBox(3, x, y, w, h, Color(255, 255, 255, 30))
    if frac > 0 then
        surface.SetDrawColor(col.r, col.g, col.b, 255)
        surface.DrawRect(x, y, math.max(2, math.floor(w * math.Clamp(frac, 0, 1))), h)
    end
    draw.SimpleText(label, "RL_Pit_Small", x, y - 1, COL_DIM, TEXT_ALIGN_LEFT, TEXT_ALIGN_BOTTOM)
    draw.SimpleText(value, "RL_Pit_Small", x + w, y - 1, COL_TXT, TEXT_ALIGN_RIGHT, TEXT_ALIGN_BOTTOM)
end

-- ------------------------------------------------------------------ HUD: pneus, combustível e pit stops
local function DrawTireHUD(st)
    local sh = ScrH()
    local w, h = math.floor(sh * 0.20), math.floor(sh * 0.285)
    local x, y = math.floor(sh * 0.02), math.floor(sh * 0.27)

    draw.RoundedBox(8, x, y, w, h, COL_BG)
    draw.SimpleText(L("PNEUS"), "RL_Pit_Small", x + 10, y + 6, COL_ACC)
    if not RL.cvTireWear:GetBool() then
        draw.SimpleText(L("sem desgaste"), "RL_Pit_Small", x + w - 10, y + 6, COL_DIM, TEXT_ALIGN_RIGHT)
    end

    local dh = math.floor(h * 0.50)
    DrawTireDiagram(x + 6, y + 28, w - 12, dh, st.tires, st.plan, nil)

    local by = y + 28 + dh + math.floor(sh * 0.026)
    local bh = math.max(8, math.floor(sh * 0.010))
    local step = math.floor(sh * 0.036)
    if st.fuelOn then
        local col = st.fuelPct > 25 and COL_GOOD or (st.fuelPct > 10 and COL_ACC or COL_BAD)
        DrawBar(x + 10, by, w - 20, bh, st.fuelPct / 100, col, L("COMBUSTÍVEL"), st.fuelPct .. "%")
    else
        draw.SimpleText(L("combustível desligado"), "RL_Pit_Small", x + 10, by - 1, COL_DIM, TEXT_ALIGN_LEFT, TEXT_ALIGN_BOTTOM)
    end
    by = by + step
    DrawBar(x + 10, by, w - 20, bh, st.healthPct / 100, DurColor(st.healthPct), L("CARRO"), st.healthPct .. "%")

    draw.SimpleText(L("PIT STOPS: %d   (%s)", st.pits, UI.Clock(st.pitTime)), "RL_Pit_Small",
        x + 10, y + h - 6, COL_DIM, TEXT_ALIGN_LEFT, TEXT_ALIGN_BOTTOM)
end

-- Faixa no topo enquanto o piloto está no pitlane: limite e velocidade atual.
local function DrawLimiter(st)
    if not st.inPit then return end
    local lp = LocalPlayer()
    local kmh = 0
    if IsValid(lp) and isfunction(lp.GetSimfphys) then
        local car = lp:GetSimfphys()
        if IsValid(car) then kmh = car:GetVelocity():Length() * RL.UpsToKmh end
    end
    local limit = RL.cvPitSpeed:GetInt()
    local over = kmh > limit + 2

    local sw, sh = ScrW(), ScrH()
    local w, h = math.floor(sh * 0.40), math.floor(sh * 0.062)
    local x, y = math.floor((sw - w) / 2), (RL.HudTopY and RL.HudTopY(0.065) or math.floor(sh * 0.065))   -- abaixo da faixa Stock Antiga

    draw.RoundedBox(8, x, y, w, h, COL_BG)
    local accent = over and Color(255, math.floor(60 + 40 * Pulse()), 50) or COL_ACC
    draw.RoundedBoxEx(8, x, y, 8, h, accent, true, false, true, false)

    draw.SimpleText(L("PITLANE"), "RL_Pit_Title", x + 22, y + h * 0.33, accent, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
    draw.SimpleText(L("limite %d km/h", limit), "RL_Pit_Small", x + 22, y + h * 0.74, COL_DIM, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
    draw.SimpleText(math.floor(kmh + 0.5) .. " km/h", "RL_Pit_Big", x + w - 16, y + h * 0.5,
        over and COL_BAD or COL_TXT, TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER)
end

-- Painel do pit stop em andamento (carro parado na vaga da fileira de pit).
local function DrawService(st)
    local svc = st.svc
    if not svc then return end

    local sw, sh = ScrW(), ScrH()
    local w, h = math.floor(sh * 0.56), math.floor(sh * 0.16)
    local x, y = math.floor((sw - w) / 2), math.floor(sh * 0.64)

    local dt = CurTime() - st.recvAt
    local left = math.max(svc.left - dt, 0)
    local itemLeft = math.max(svc.itemLeft - dt, 0)
    local frac = (svc.total > 0) and (1 - left / svc.total) or 1

    local serving = svc.item == I.PENALTY          -- parado cumprindo a punição de tempo, antes do trabalho no carro
    draw.RoundedBox(10, x, y, w, h, COL_BG)
    draw.SimpleText(serving and L("PUNIÇÃO DE TEMPO") or L("PIT STOP"), "RL_Pit_Title", x + 18, y + h * 0.20,
        serving and COL_BAD or COL_ACC, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
    draw.SimpleText(string.format("%.1f s", left), "RL_Pit_Big", x + w - 18, y + h * 0.26, COL_TXT,
        TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER)

    local job = RL.PitItemName[svc.item] and L(RL.PitItemName[svc.item]) or "..."
    draw.SimpleText(string.format("%s   (%.1f s)", job, itemLeft), "RL_Pit_Row", x + 18, y + h * 0.52,
        COL_TXT, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)

    local bx, bw, bh = x + 18, w - 36, math.max(10, math.floor(h * 0.14))
    local by = y + h - bh - math.floor(h * 0.12)
    draw.RoundedBox(4, bx, by, bw, bh, Color(255, 255, 255, 35))
    surface.SetDrawColor(COL_GOOD.r, COL_GOOD.g, COL_GOOD.b, 255)
    surface.DrawRect(bx, by, math.max(2, math.floor(bw * frac)), bh)
end

local function SlotTxt(st)
    return (st.slot or 0) > 0 and L(" (vaga %d)", st.slot) or ""
end

-- Aviso de drive-through: enquanto houver um pendente o pit stop está bloqueado; só passar pelo pitlane e sair.
local function DtText(st)
    local laps = ""
    if st.dtLaps == 1 then laps = L("  -  ÚLTIMA VOLTA para cumprir")
    elseif st.dtLaps > 1 and st.dtLaps < 15 then laps = L("  -  %d voltas de prazo", st.dtLaps) end
    local n = (st.dt > 1) and string.format(" (%d)", st.dt) or ""
    if st.dtRun then
        return L("DRIVE-THROUGH: siga pelo pitlane SEM PARAR até a saída"), COL_ACC
    end
    return L("DRIVE-THROUGH PENDENTE%s: pit stop BLOQUEADO - passe pelo pitlane sem parar%s", n, laps), COL_BAD
end

local function DrawDriveThrough(st)
    if (st.dt or 0) <= 0 then return end
    local sw, sh = ScrW(), ScrH()
    local txt, col = DtText(st)
    draw.SimpleTextOutlined(txt, "RL_Pit_Row", sw / 2, sh * 0.80, col, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER,
        2, Color(0, 0, 0, 220))
end

-- Dica na parte de baixo da tela quando há um pit stop planejado.
local function DrawHint(st)
    if st.plan == 0 or st.svc or (st.dt or 0) > 0 then return end          -- com drive-through pendente quem fala é o aviso dele

    local sw, sh = ScrW(), ScrH()
    local list, total = RL.PitServiceList(st.plan, st.fuelSecs, st.repairSecs, st.penTime)
    local txt, col
    if not st.hasBox then
        txt, col = L("Pit stop planejado, mas você não tem vaga na fileira de pit (fale com um admin)."), COL_BAD
    elseif st.inBox then
        txt, col = L("PARE NA SUA VAGA%s para começar o pit stop", SlotTxt(st)), COL_ACC
    else
        txt, col = L("Pit stop planejado (%.1f s): vá até a sua vaga%s da fileira de pit", total, SlotTxt(st)), COL_TXT
    end
    if #list == 0 then txt, col = L("Pit stop planejado: nada a fazer agora (tanque cheio e carro inteiro)."), COL_DIM end

    draw.SimpleTextOutlined(txt, "RL_Pit_Row", sw / 2, sh * 0.86, col, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER,
        2, Color(0, 0, 0, 220))
end

-- ------------------------------------------------------------------ HUD: o menu de pit (tecla M)
-- (traduzido na hora de usar, guardando o resultado por idioma: o jogador pode trocar de idioma com o jogo aberto)
local rowShortLang, rowShortTxt
local function RowShort(i)
    if rowShortLang ~= RL.CurLang then
        rowShortLang = RL.CurLang
        rowShortTxt = { L("Dianteiro esquerdo"), L("Dianteiro direito"), L("Traseiro esquerdo"), L("Traseiro direito"), L("Reabastecer"), L("Consertar o carro"),
            L("Cumprir punição de tempo") }
    end
    return rowShortTxt[i]
end

local function DrawPitMenu(st)
    local m = RL.PitMenu
    local sh = ScrH()

    local w      = math.floor(sh * 0.46)
    local headH  = math.floor(sh * 0.05)
    local diagH  = math.floor(sh * 0.175)
    local rowH   = math.floor(sh * 0.039)
    local footH  = math.floor(sh * 0.105)
    local h      = headH + diagH + rowH * RL.PitItemCount + footH + 14
    -- à esquerda, acima do painel de tempos de volta (que fica logo acima da vida do GMod, a partir de 77% da altura)
    local x      = math.floor(sh * 0.02)
    local y      = math.max(math.floor(sh * 0.12), math.min(math.floor(sh * 0.24), math.floor(sh * 0.76) - h))

    draw.RoundedBox(10, x, y, w, h, Color(12, 14, 20, 232))
    draw.RoundedBoxEx(10, x, y, w, headH, COL_ACC, true, true, false, false)
    draw.SimpleText(L("MENU DE PIT"), "RL_Pit_Title", x + 14, y + headH / 2, Color(20, 20, 20), TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
    draw.SimpleText(L("pit stops: %d", st.pits), "RL_Pit_Small", x + w - 14, y + headH / 2, Color(20, 20, 20),
        TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER)

    local selTire = (m.sel <= 4) and m.sel or nil
    DrawTireDiagram(x + 8, y + headH + 4, w - 16, diagH - 8, st.tires, m.plan, selTire)

    -- linhas: 4 pneus, combustível, conserto
    local y0 = y + headH + diagH
    for i = 1, RL.PitItemCount do
        local ry = y0 + (i - 1) * rowH
        local mid = ry + rowH / 2
        local on = bit.band(m.plan, bit.lshift(1, i - 1)) ~= 0
        local isSel = (m.sel == i)

        if isSel then
            draw.RoundedBox(4, x + 6, ry + 1, w - 12, rowH - 2, Color(255, 196, 0, 38))
            Triangle(x + 12, mid, math.floor(rowH * 0.42), COL_ACC)
        elseif i % 2 == 0 then
            draw.RoundedBox(4, x + 6, ry + 1, w - 12, rowH - 2, Color(255, 255, 255, 10))
        end

        -- nome (e, para os pneus, o grupo)
        local label = (i <= 4) and L("Pneu %s", string.lower(RowShort(i))) or RowShort(i)
        draw.SimpleText(UI.FitText(label, "RL_Pit_Row", math.floor(w * 0.50)), "RL_Pit_Row", x + math.floor(w * 0.075), mid,
            isSel and COL_ACC or COL_TXT, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)

        -- situação atual: durabilidade, combustível ou vida do carro
        local pct, pctCol = nil, COL_TXT
        local pctTxt
        if i <= 4 then pct, pctCol = st.tires[i], DurColor(st.tires[i])
        elseif i == I.FUEL then pct, pctCol = st.fuelPct, (st.fuelOn and DurColor(st.fuelPct) or COL_DIM)
        elseif i == I.PENALTY then
            -- punição de tempo que ele leva no resultado (vermelho = tem o que cumprir)
            pctTxt = (st.penTime > 0) and string.format("+%ds", math.floor(st.penTime + 0.5)) or "0s"
            pctCol = (st.penTime > 0) and COL_BAD or COL_DIM
        else pct, pctCol = st.healthPct, DurColor(st.healthPct) end
        draw.SimpleText(pctTxt or (pct .. "%"), "RL_Pit_Row", x + math.floor(w * 0.645), mid, pctCol, TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER)

        -- ativado ou não
        local cw, ch = math.floor(w * 0.115), math.floor(rowH * 0.62)
        local cx = x + math.floor(w * 0.675)
        local chipCol = on and Color(40, 160, 80) or Color(70, 78, 92)
        if (i == I.FUEL and not st.fuelOn) or (i == I.PENALTY and st.penTime <= 0) then chipCol = Color(50, 54, 62) end
        draw.RoundedBox(5, cx, mid - ch / 2, cw, ch, chipCol)
        draw.SimpleText(on and L("SIM") or L("NÃO"), "RL_Pit_Small", cx + cw / 2, mid, Color(255, 255, 255),
            TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)

        -- tempo que o item soma ao pit stop
        local secs
        if i <= 4 then secs = RL.cvPitTireTime:GetFloat()
        elseif i == I.FUEL then secs = st.fuelSecs
        elseif i == I.PENALTY then secs = (st.penTime > 0) and st.penTime or -1
        else secs = st.repairSecs end

        local tt, tc
        if secs < 0 then tt, tc = (i == I.FUEL) and L("cheio") or ((i == I.PENALTY) and L("sem") or "ok"), COL_DIM
        else tt, tc = string.format("+%.1fs", secs), on and COL_ACC or COL_DIM end
        draw.SimpleText(tt, "RL_Pit_Row", x + w - 12, mid, tc, TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER)
    end

    -- rodapé: tempo total, situação da vaga de pit e as teclas
    local fy = y0 + rowH * RL.PitItemCount + 6
    surface.SetDrawColor(255, 255, 255, 40)
    surface.DrawRect(x + 10, fy, w - 20, 1)

    local list, total = RL.PitServiceList(m.plan, st.fuelSecs, st.repairSecs, st.penTime)
    draw.SimpleText(L("Tempo estimado de pit:"), "RL_Pit_Row", x + 14, fy + footH * 0.20, COL_TXT, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
    draw.SimpleText(string.format("%.1f s", total), "RL_Pit_Title", x + w - 14, fy + footH * 0.20,
        (#list > 0) and COL_ACC or COL_DIM, TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER)

    local status, scol
    if st.dt > 0 and not st.svc then status, scol = L("Drive-through pendente: pit stop bloqueado. Só passe pelo pitlane."), COL_BAD
    elseif not st.hasBox then status, scol = L("Você não tem vaga na fileira de pit: fale com um admin."), COL_BAD
    elseif st.svc then status, scol = L("Pit stop em andamento..."), COL_ACC
    elseif st.inBox then status, scol = L("Você está na sua vaga%s: pare o carro para começar.", SlotTxt(st)), COL_GOOD
    else status, scol = L("Pare dentro da sua vaga%s da fileira de pit para executar.", SlotTxt(st)), COL_DIM end
    draw.SimpleText(UI.FitText(status, "RL_Pit_Small", w - 28), "RL_Pit_Small", x + 14, fy + footH * 0.46, scol, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)

    local keyName = input.GetKeyName(RL.cvPitKey:GetInt()) or "?"
    draw.SimpleText(UI.FitText(L("CIMA / BAIXO: escolher     DIREITA: ativar     ESQUERDA: desativar"), "RL_Pit_Small", w - 28),
        "RL_Pit_Small", x + 14, fy + footH * 0.70, COL_DIM, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
    draw.SimpleText(L("Tecla %s: fechar o menu (o plano é guardado)", string.upper(keyName)), "RL_Pit_Small",
        x + 14, fy + footH * 0.89, COL_DIM, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
end

hook.Add("HUDPaint", "RL_PitHUD", function()
    local me = RL.MyRacer()
    if not me then return end

    local c, st, m = RL.Client, RL.Pit, RL.PitMenu
    local racing = c.phase == S.RACING and Fresh()

    if racing then
        DrawLimiter(st)
        if not m.open then
            DrawTireHUD(st)
            DrawHint(st)
        end
        DrawService(st)
        DrawDriveThrough(st)
    end
    if m.open then DrawPitMenu(st) end
end)

-- ------------------------------------------------------------------ zonas de pit no mundo
local zoneCache, zoneNext = {}, 0
function RL.GetPitZones(force)
    if force or CurTime() > zoneNext then
        zoneNext = CurTime() + 0.5
        zoneCache = ents.FindByClass("rl_pitzone")
    end
    return zoneCache
end

local COL_ENTRY = Color(255, 140, 0)
local COL_EXIT  = Color(170, 110, 255)
local COL_SLOT  = Color(255, 70, 200)
local COL_ROW   = Color(255, 255, 255)
local COL_MINE  = Color(0, 230, 200)

local function DrawBoxZone(pos, fwd, right, width, length, col, alpha)
    local hw, hl = width * 0.5, length * 0.5
    local lift = Vector(0, 0, 3)
    local p1 = pos - fwd * hl - right * hw + lift
    local p2 = pos + fwd * hl - right * hw + lift
    local p3 = pos + fwd * hl + right * hw + lift
    local p4 = pos - fwd * hl + right * hw + lift

    local fill = Color(col.r, col.g, col.b, alpha)
    render.SetColorMaterial()
    render.DrawQuad(p1, p2, p3, p4, fill)
    render.DrawQuad(p4, p3, p2, p1, fill)

    local edge = Color(col.r, col.g, col.b, 255)
    render.DrawLine(p1, p2, edge, true)
    render.DrawLine(p2, p3, edge, true)
    render.DrawLine(p3, p4, edge, true)
    render.DrawLine(p4, p1, edge, true)

    local up = Vector(0, 0, 70)                         -- hastes nos cantos, para enxergar de longe
    for _, p in ipairs({ p1, p2, p3, p4 }) do render.DrawLine(p, p + up, edge, true) end
end

-- Contorno da fileira inteira (de uma ponta à outra) e, dentro dele, uma vaga por piloto.
-- start/forward/right = como em RL.PitRowFromPoints; n = número de vagas; slotFn(i) devolve (cor, alpha, texto) ou nil
-- para não desenhar a vaga i. outline = cor do contorno da fileira inteira (nil = sem contorno).
local function DrawRow(start, forward, right, n, slotFn, outline, outlineAlpha, labelAng)
    local len, wid, gap = RL.PitSlotSizes()
    local cell = len + gap
    if outline then
        local total = math.max(n, 1) * cell
        DrawBoxZone(start + forward * (total * 0.5), forward, right, wid, total, outline, outlineAlpha)
    end
    local eye = EyePos()
    for i = 1, math.max(n, 1) do
        local col, alpha, label = slotFn(i)
        if col then
            local c = start + forward * ((i - 0.5) * cell)
            DrawBoxZone(c, forward, right, wid, len, col, alpha)
            if label and eye:DistToSqr(c) < 6000 * 6000 then
                UI.DrawLabel(c + Vector(0, 0, 110), labelAng, label, col)
            end
        end
    end
end

hook.Add("PostDrawTranslucentRenderables", "RL_DrawPit", function(depth, skybox, skybox3d)
    if skybox or skybox3d then return end
    local racing = RL.Client.phase == S.RACING
    local lp = LocalPlayer()
    if not IsValid(lp) then return end
    local myKey = RL.PlayerKey(lp)
    local eye = EyePos()

    for _, z in ipairs(RL.GetPitZones()) do
        if IsValid(z) then
            local kind, pos = z:GetKind(), z:GetPos()
            if kind == K.ROW then
                local order = RL.PitRowOrder
                local n = z:GetSlots()
                -- durante a corrida cada piloto só vê a PRÓPRIA vaga; fora dela aparece a fileira toda
                DrawRow(pos, z:GetForward(), z:GetRight(), n, function(i)
                    local e = order[i]
                    local mine = e ~= nil and e.key == myKey
                    if racing and not mine then return nil end
                    return mine and COL_MINE or COL_SLOT, racing and 45 or 35,
                        L("VAGA %d%s", i, e and (" - " .. e.name) or "")
                end, (not racing) and COL_ROW or nil, 10, z:GetAngles())
            elseif not racing then                    -- entrada/saída: invisíveis durante a corrida, como os checkpoints
                local col = (kind == K.ENTRY) and COL_ENTRY or COL_EXIT
                UI.DrawRect(pos, z:GetRight(), z:GetUp(), z:GetGateWidth(), z:GetGateHeight(), col, 30)
                UI.DrawArrow(pos, z:GetForward(), col)
                if eye:DistToSqr(pos) < 6000 * 6000 then
                    UI.DrawLabel(pos + z:GetUp() * (z:GetGateHeight() * 0.5 + 30), z:GetAngles(),
                        (kind == K.ENTRY) and L("ENTRADA DO PITLANE") or L("SAÍDA DO PITLANE"), col)
                end
            end
        end
    end
end)

-- Pré-visualização enquanto a ferramenta está em modo pit (chamada por DrawToolPreview, em cl_race.lua).
function RL.DrawPitToolPreview(wep, lp, tr)
    local mode = wep:GetMode()
    local yellow, green, red = Color(255, 196, 0), Color(90, 230, 120), Color(255, 90, 80)

    if not wep:GetHasA() then
        if tr.Hit then render.DrawWireframeSphere(tr.HitPos, 10, 8, 8, yellow, true) end
        return
    end

    local a = wep:GetPointA()
    render.DrawWireframeSphere(a, 12, 8, 8, green, true)
    if not tr.Hit then return end

    local alpha = 40 + 25 * math.sin(CurTime() * 6)

    if mode == K.ROW then
        local n = #RL.PitRowOrder
        local row = RL.PitRowFromPoints(a, tr.HitPos, n)
        if not row then
            render.DrawLine(a, tr.HitPos, red, true)
            return
        end
        local ang = Angle(0, row.yaw, 0)
        DrawRow(row.start, row.forward, row.right, row.n, function(i)
            return green, alpha, L("VAGA %d", i)
        end, green, 10, ang)
        UI.DrawLabel(row.center + Vector(0, 0, 160), ang,
            L("FILEIRA DE PIT   %d vagas   %d x %d", n, math.floor(row.length + 0.5), math.floor(row.width + 0.5)), green)
    else
        local g = RL.GateFromPoints(a, tr.HitPos, lp:EyePos(), lp:GetAimVector(), RL.cvGateHeight:GetInt())
        if not g then
            render.DrawLine(a, tr.HitPos, red, true)
            return
        end
        UI.DrawRect(g.center, g.line, Vector(0, 0, 1), g.width, g.height, green, alpha)
        UI.DrawArrow(g.center, g.forward, green)
        UI.DrawLabel(g.center + Vector(0, 0, g.height * 0.5 + 30), Angle(0, g.yaw, 0),
            ((mode == K.ENTRY) and L("ENTRADA DO PITLANE") or L("SAÍDA DO PITLANE")) .. "   " ..
            math.floor(g.width) .. " x " .. math.floor(g.height), green)
    end
end

-- =====================================================================
--  ABAS DO MENU (admin)
-- =====================================================================
local function SendAct(act, writer)
    net.Start("RL_Action")
    net.WriteUInt(act, 5)
    if writer then writer() end
    net.SendToServer()
end

local function CloseMainMenu()
    if IsValid(RL.Menu) then RL.Menu:Close() end        -- fecha o menu para o admin poder clicar na pista
end

-- ------------------------------------------------------------------ aba: Pit (pitlane e fileira de pit)
function RL.BuildPitTab(sheet)
    local p = vgui.Create("DPanel", sheet)
    p.Paint = UI.PaintLight
    p:DockPadding(14, 12, 14, 12)

    local info = UI.Lbl(p, L("COMO USAR: o PITLANE é marcado por duas linhas (como os checkpoints): a ENTRADA e a SAÍDA. Entre elas o limite de velocidade vale. Os boxes formam uma FILEIRA DE PIT: um único retângulo no chão, dividido em vagas iguais, uma por piloto inscrito (ela cresce sozinha quando entra mais gente). Clique em CRIAR / MOVER, marque o começo da fileira e depois a direção. Use SUBIR / DESCER para escolher a vaga de cada piloto. O piloto aperta M (menu de pit) e para dentro da sua vaga para fazer o pit stop. O tamanho das vagas fica na aba Ajustes de Pit."),
        "RL_UI_Text", UI.COL_DARK, 92)
    info:SetWrap(true)

    -- ---------------------------------------------------------- entrada e saída do pitlane
    UI.Lbl(p, L("Pitlane"), "RL_UI_Head", UI.COL_DARK, 24)

    p.zone = {}
    local function ZoneRow(kind, title, noFlip, statusW)
        local row = vgui.Create("DPanel", p)
        row:Dock(TOP)
        row:SetTall(38)
        row:DockMargin(0, 4, 0, 0)
        row.Paint = function(s, w, h) draw.RoundedBox(6, 0, 0, w, h, Color(250, 250, 252)) end

        local name = vgui.Create("DLabel", row)
        name:Dock(LEFT)
        name:SetWide(190)
        name:DockMargin(10, 0, 0, 0)
        name:SetFont("RL_UI_Head")
        name:SetTextColor(UI.COL_DARK)
        name:SetText(title)

        local status = vgui.Create("DLabel", row)
        status:Dock(LEFT)
        status:SetWide(statusW or 130)
        status:SetFont("RL_UI_Text")

        local bTool = UI.Btn(row, L("CRIAR / MOVER"), UI.COL_BTN_BLUE)
        bTool:Dock(LEFT)
        bTool:SetWide(150)
        bTool:DockMargin(0, 4, 8, 4)
        bTool.DoClick = function(s)
            if not s.RLEnabled then return end
            surface.PlaySound("garrysmod/ui_click.wav")
            SendAct(A.PITTOOL, function() net.WriteUInt(kind, 2) end)
            CloseMainMenu()
        end

        local bFlip
        if not noFlip then            -- a fileira não inverte: se ficou ao contrário, é só criar de novo
            bFlip = UI.Btn(row, L("INVERTER"), UI.COL_BTN_GREY)
            bFlip:Dock(LEFT)
            bFlip:SetWide(110)
            bFlip:DockMargin(0, 4, 8, 4)
            bFlip.DoClick = function(s)
                local z = p.zone[kind].ent
                if not s.RLEnabled or not IsValid(z) then return end
                surface.PlaySound("garrysmod/ui_click.wav")
                SendAct(A.PITFLIP, function() net.WriteUInt(z:EntIndex(), 14) end)
            end
        end

        local bDel = UI.Btn(row, L("APAGAR"), UI.COL_BTN_RED)
        bDel:Dock(LEFT)
        bDel:SetWide(100)
        bDel:DockMargin(0, 4, 0, 4)
        bDel.DoClick = function(s)
            local z = p.zone[kind].ent
            if not s.RLEnabled or not IsValid(z) then return end
            surface.PlaySound("garrysmod/ui_click.wav")
            SendAct(A.PITDEL, function() net.WriteUInt(z:EntIndex(), 14) end)
        end

        p.zone[kind] = { status = status, tool = bTool, flip = bFlip, del = bDel, ent = nil }
    end
    ZoneRow(K.ENTRY, L("Entrada do pitlane"))
    ZoneRow(K.EXIT,  L("Saída do pitlane"))

    UI.Lbl(p, L("Limite de velocidade, tempos do pit stop e desgaste dos pneus: aba  Ajustes de Pit."),
        "RL_UI_Text", UI.COL_DIM, 22):DockMargin(0, 6, 0, 0)

    -- ---------------------------------------------------------- fileira de pit
    UI.Lbl(p, "", "RL_UI_Text", UI.COL_DARK, 4)
    UI.Lbl(p, L("Fileira de pit  (uma vaga por piloto inscrito)"), "RL_UI_Head", UI.COL_DARK, 24)
    ZoneRow(K.ROW, L("Fileira de pit"), true, 190)

    UI.Lbl(p, L("Ordem das vagas  (a vaga 1 é a que fica no começo da fileira)"), "RL_UI_Text", UI.COL_DIM, 22):DockMargin(0, 6, 0, 0)

    local rowB = vgui.Create("DPanel", p)
    rowB:Dock(BOTTOM)
    rowB:SetTall(34)
    rowB:DockMargin(0, 8, 0, 0)
    rowB.Paint = function() end

    p.bUp = UI.Btn(rowB, L("SUBIR UMA VAGA"), UI.COL_BTN_BLUE)
    p.bUp:Dock(LEFT)
    p.bUp:SetWide(230)
    p.bUp:DockMargin(0, 0, 8, 0)

    p.bDown = UI.Btn(rowB, L("DESCER UMA VAGA"), UI.COL_BTN_BLUE)
    p.bDown:Dock(LEFT)
    p.bDown:SetWide(230)

    local lv = vgui.Create("DListView", p)
    lv:Dock(FILL)
    lv:DockMargin(0, 4, 0, 0)
    lv:SetMultiSelect(false)
    lv:AddColumn(L("Vaga")):SetFixedWidth(70)
    lv:AddColumn(L("Piloto"))
    lv:AddColumn(L("Situação")):SetFixedWidth(120)
    p.lvSlots = lv

    local function MoveSelected(down)
        return function(s)
            if not s.RLEnabled then return end
            local line = lv:GetSelected()[1]
            if not (line and line.RLSlot) then
                UI.PushToast(L("Selecione um piloto na lista."), 3)
                return
            end
            local n = #RL.PitRowOrder
            local j = down and line.RLSlot + 1 or line.RLSlot - 1
            if j < 1 or j > n then return end
            surface.PlaySound("garrysmod/ui_click.wav")
            local idx = line.RLSlot
            SendAct(A.PITMOVE, function()
                net.WriteUInt(idx, 6)
                net.WriteBool(down)
            end)
        end
    end
    p.bUp.DoClick   = MoveSelected(false)
    p.bDown.DoClick = MoveSelected(true)

    p.RLRefresh = function()
        local c = RL.Client
        local editable = c.phase == S.LOBBY or c.phase == S.FINISHED
        local zones = RL.GetPitZones(true)

        -- entrada, saída e fileira
        for kind, zr in pairs(p.zone) do
            zr.ent = nil
            for _, z in ipairs(zones) do
                if IsValid(z) and z:GetKind() == kind then zr.ent = z end
            end
            local has = IsValid(zr.ent)
            local txt = L("não definida")
            if has and kind == K.ROW then
                local n = zr.ent:GetSlots()
                local _, wid = RL.PitSlotSizes()
                txt = L("%d vagas  %d x %d", n, math.floor(RL.PitRowLength(n) + 0.5), math.floor(wid + 0.5))
            elseif has then
                txt = string.format("%d x %d", math.floor(zr.ent:GetGateWidth() + 0.5), math.floor(zr.ent:GetGateHeight() + 0.5))
            end
            zr.status:SetText(txt)
            zr.status:SetTextColor(has and Color(30, 140, 70) or UI.COL_BAD_D)
            zr.tool.RLEnabled = editable
            if zr.flip then zr.flip.RLEnabled = editable and has end
            zr.del.RLEnabled  = editable and has
        end

        -- ordem das vagas
        local order = RL.PitRowOrder
        local online = {}
        for _, pl in ipairs(player.GetAll()) do online[RL.PlayerKey(pl)] = true end

        local parts = {}
        for i, e in ipairs(order) do parts[i] = e.key .. "|" .. e.name end
        local lsig = table.concat(parts, ",")
        if lsig ~= lv.RLSig then
            local sel = lv:GetSelected()[1]
            local selKey = sel and sel.RLKey
            lv.RLSig = lsig
            lv:Clear()
            lv.RLLines = {}
            for i, e in ipairs(order) do
                local line = lv:AddLine("", "", "")
                line.RLKey, line.RLSlot = e.key, i
                lv.RLLines[i] = line
                if e.key == selKey then lv:SelectItem(line) end        -- a seleção acompanha o piloto que subiu/desceu
            end
        end
        for i, e in ipairs(order) do
            local line = lv.RLLines[i]
            if line then
                line:SetColumnText(1, tostring(i))
                line:SetColumnText(2, e.name ~= "" and e.name or "?")
                line:SetColumnText(3, online[e.key] and L("conectado") or L("offline"))
            end
        end

        p.bUp.RLEnabled   = editable and #order > 1
        p.bDown.RLEnabled = editable and #order > 1
    end

    return p, L("Pit"), "icon16/car.png"
end

-- ------------------------------------------------------------------ aba: Ajustes de Pit (velocidade, tempos e pneus)
local function SendPitCfg(p)
    if p.RLUpdating then return end
    p.RLLastEdit = CurTime()
    timer.Create("RL_PitCfgSend", 0.4, 1, function()
        if not IsValid(p) then return end
        net.Start("RL_Action")
        net.WriteUInt(A.PITCFG, 5)
        net.WriteUInt(math.Clamp(math.floor(p.sSpeed:GetValue() + 0.5), 20, 200), 8)
        net.WriteUInt(math.Clamp(math.floor(p.sTire:GetValue() * 10 + 0.5), 5, 300), 10)
        net.WriteUInt(math.Clamp(math.floor(p.sFuel:GetValue() * 10 + 0.5), 0, 600), 10)
        net.WriteUInt(math.Clamp(math.floor(p.sRepair:GetValue() * 10 + 0.5), 0, 600), 10)
        net.WriteBool(p.chkWear:GetChecked())
        net.WriteUInt(math.Clamp(math.floor(p.sLife:GetValue() + 0.5), 1, 60), 6)
        net.WriteUInt(math.Clamp(math.floor(p.sGrip:GetValue() + 0.5), 20, 95), 7)
        net.WriteUInt(math.Clamp(math.floor(p.sSlotLen:GetValue() + 0.5), 100, 600), 10)
        net.WriteUInt(math.Clamp(math.floor(p.sSlotWid:GetValue() + 0.5), 100, 600), 10)
        net.WriteUInt(math.Clamp(math.floor(p.sSlotGap:GetValue() + 0.5), 0, 200), 10)
        net.WriteUInt(math.Clamp(math.floor(p.sDtLaps:GetValue() + 0.5), 0, 10), 4)
        net.WriteUInt(math.Clamp(math.floor(p.sDtTime:GetValue() + 0.5), 0, 120), 7)
        net.SendToServer()
    end)
end

function RL.BuildPitCfgTab(sheet)
    local p = vgui.Create("DPanel", sheet)
    p.Paint = UI.PaintLight
    p:DockPadding(14, 12, 14, 12)
    p.RLUpdating = true                 -- montar a aba não pode contar como "o admin mexeu" (não envia nada ao servidor)

    -- a aba é mais comprida que a janela: tudo fica dentro de um painel com barra de rolagem lateral
    local scroll = vgui.Create("DScrollPanel", p)
    scroll:Dock(FILL)
    local box = scroll:GetCanvas()

    local function Section(text)
        UI.Lbl(box, "", "RL_UI_Text", UI.COL_DARK, 6)
        UI.Lbl(box, text, "RL_UI_Head", UI.COL_DARK, 24)
    end
    local function Tenths(label, min, max, cvar)
        local s = UI.Slider(box, label, min, max, cvar:GetFloat(), function() SendPitCfg(p) end)
        s:SetDecimals(1)
        return s
    end

    UI.Lbl(box, L("Pitlane"), "RL_UI_Head", UI.COL_DARK, 24)
    p.sSpeed = UI.Slider(box, L("Limite de velocidade no pitlane (km/h)"), 20, 200, RL.cvPitSpeed:GetInt(), function() SendPitCfg(p) end)

    Section(L("Vagas da fileira de pit  (cada piloto inscrito ganha uma vaga; só muda fora da corrida)"))
    p.sSlotLen = UI.Slider(box, L("Comprimento de cada vaga (unidades, ao longo da fileira)"), 100, 600, RL.cvPitSlotLen:GetInt(), function() SendPitCfg(p) end)
    p.sSlotWid = UI.Slider(box, L("Largura da vaga e da fileira (unidades)"), 100, 600, RL.cvPitSlotWid:GetInt(), function() SendPitCfg(p) end)
    p.sSlotGap = UI.Slider(box, L("Folga entre uma vaga e a seguinte (unidades)"), 0, 200, RL.cvPitSlotGap:GetInt(), function() SendPitCfg(p) end)

    Section(L("Punições no pit"))
    p.sDtLaps = UI.Slider(box, L("Prazo do drive-through (voltas; 0 = sem prazo)"), 0, 10, RL.cvDtLaps:GetInt(), function() SendPitCfg(p) end)
    p.sDtTime = UI.Slider(box, L("Tempo somado se não cumprir o drive-through (s)"), 0, 120, RL.cvDtTime:GetInt(), function() SendPitCfg(p) end)

    Section(L("Tempo de cada serviço do pit stop  (somam ao tempo parado na vaga de pit)"))
    p.sTire   = Tenths(L("Trocar cada pneu (segundos)"), 0.5, 30, RL.cvPitTireTime)
    p.sFuel   = Tenths(L("Encher o tanque vazio (segundos; proporcional ao que falta)"), 0, 60, RL.cvPitFuelTime)
    p.sRepair = Tenths(L("Consertar o carro todo (segundos; proporcional ao dano)"), 0, 60, RL.cvPitRepairTime)

    Section(L("Desgaste dos pneus"))
    p.chkWear = UI.Check(box, L("Pneus desgastam durante a corrida e perdem aderência"), function() SendPitCfg(p) end)
    p.sLife = UI.Slider(box, L("Duração de um jogo de pneus (minutos em ritmo de corrida)"), 1, 60, RL.cvTireLife:GetInt(), function() SendPitCfg(p) end)
    p.sGrip = UI.Slider(box, L("Aderência que sobra com o pneu totalmente gasto (%)"), 20, 95, RL.cvTireMinGrip:GetInt(), function() SendPitCfg(p) end)

    local note = UI.Lbl(box, "", "RL_UI_Text", UI.COL_DIM, 54)
    note:DockMargin(0, 10, 0, 0)
    note:SetWrap(true)
    p.note = note

    p.chkWear:SetValue(RL.cvTireWear:GetBool())     -- o checkbox nasce marcado conforme o servidor
    p.RLUpdating = false

    p.RLRefresh = function()
        if CurTime() - (p.RLLastEdit or 0) > 1.5 then
            p.RLUpdating = true
            local function Sync(slider, value)
                if math.abs(slider:GetValue() - value) > 0.05 then slider:SetValue(value) end
            end
            Sync(p.sSpeed,  RL.cvPitSpeed:GetInt())
            Sync(p.sTire,   RL.cvPitTireTime:GetFloat())
            Sync(p.sFuel,   RL.cvPitFuelTime:GetFloat())
            Sync(p.sRepair, RL.cvPitRepairTime:GetFloat())
            Sync(p.sLife,   RL.cvTireLife:GetInt())
            Sync(p.sGrip,   RL.cvTireMinGrip:GetInt())
            Sync(p.sSlotLen, RL.cvPitSlotLen:GetInt())
            Sync(p.sSlotWid, RL.cvPitSlotWid:GetInt())
            Sync(p.sSlotGap, RL.cvPitSlotGap:GetInt())
            Sync(p.sDtLaps, RL.cvDtLaps:GetInt())
            Sync(p.sDtTime, RL.cvDtTime:GetInt())
            if p.chkWear:GetChecked() ~= RL.cvTireWear:GetBool() then p.chkWear:SetValue(RL.cvTireWear:GetBool()) end
            p.RLUpdating = false
        end

        local fuelCv = GetConVar("sv_simfphys_fuel")
        local fuelOn = fuelCv and fuelCv:GetBool()
        p.note:SetText(L("Reabastecer usa o combustível do simfphys: ") ..
            (fuelOn and L("ligado neste servidor.") or L("DESLIGADO neste servidor (sv_simfphys_fuel 0): o item some do pit stop.")) ..
            L("  Vale para todos os pilotos; os ajustes são salvos automaticamente."))
        p.note:SetTextColor(fuelOn and UI.COL_DIM or UI.COL_BAD_D)
    end

    return p, L("Ajustes de Pit"), "icon16/wrench.png"
end
