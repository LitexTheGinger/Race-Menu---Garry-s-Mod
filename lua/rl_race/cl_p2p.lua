-- =====================================================================
--  cl_p2p.lua  -  Push to Pass: tecla do piloto e aba de ajustes do admin (cliente)
--
--  Não desenha nada: o estado do P2P aparece no botão PUSH da HUD de corrida (cl_simfphys_racehud.lua),
--  que lê as variáveis de rede SimHUD_PushActive / SimHUD_PushValue / SimHUD_PushLocked do jogador.
-- =====================================================================
local A  = RL.Action
local UI = RL.UI
local L    = RL.L                      -- tradução (veja sh_lang.lua)

-- ------------------------------------------------------------------ tecla
local keyWas = false

hook.Add("Think", "RL_P2PKey", function()
    local key = RL.cvP2PKey:GetInt()
    if key <= 0 then keyWas = false return end

    local down = input.IsButtonDown(key)
    local edge = down and not keyWas                  -- só no instante em que a tecla é apertada
    keyWas = down
    if not edge then return end

    if RL.UIBusy and RL.UIBusy() then return end      -- chat, console, menus: a tecla é só digitação
    local lp = LocalPlayer()
    if not (IsValid(lp) and lp:InVehicle() and RL.MyRacer()) then return end

    net.Start("RL_P2P")
    net.SendToServer()
end)

-- ------------------------------------------------------------------ aba: Push to Pass (admin)
local function SendP2PCfg(p)
    if p.RLUpdating then return end
    p.RLLastEdit = CurTime()
    timer.Create("RL_P2PCfgSend", 0.4, 1, function()
        if not IsValid(p) then return end
        local function Int(slider, lo, hi) return math.Clamp(math.floor(slider:GetValue() + 0.5), lo, hi) end
        net.Start("RL_Action")
        net.WriteUInt(A.P2PCFG, 5)
        net.WriteBool(p.chkOn:GetChecked())
        net.WriteUInt(Int(p.sCount, 1, 99), 7)
        net.WriteUInt(Int(p.sDur, 1, 120), 7)
        net.WriteUInt(Int(p.sCool, 0, 600), 10)
        net.WriteUInt(Int(p.sHP, 1, 300), 9)
        net.SendToServer()
    end)
end

function RL.BuildP2PTab(sheet)
    local p = vgui.Create("DPanel", sheet)
    p.Paint = UI.PaintLight
    p:DockPadding(14, 12, 14, 12)
    p.RLUpdating = true                 -- montar a aba não pode contar como "o admin mexeu" (não envia nada ao servidor)

    UI.Lbl(p, L("Push to Pass (P2P)"), "RL_UI_Head", UI.COL_DARK, 24)
    p.chkOn = UI.Check(p, L("Push to Pass ligado nas corridas"), function() SendP2PCfg(p) end)

    UI.Lbl(p, "", "RL_UI_Text", UI.COL_DARK, 6)
    UI.Lbl(p, L("Limites de cada piloto"), "RL_UI_Head", UI.COL_DARK, 24)
    p.sCount = UI.Slider(p, L("Quantidade de P2P por piloto na corrida"), 1, 99, RL.cvP2PCount:GetInt(), function() SendP2PCfg(p) end)
    p.sDur   = UI.Slider(p, L("Duração de cada P2P (segundos)"), 1, 120, RL.cvP2PDuration:GetInt(), function() SendP2PCfg(p) end)
    p.sCool  = UI.Slider(p, L("Espera para usar de novo, depois que o P2P termina (segundos)"), 0, 600, RL.cvP2PCooldown:GetInt(), function() SendP2PCfg(p) end)

    UI.Lbl(p, "", "RL_UI_Text", UI.COL_DARK, 6)
    UI.Lbl(p, L("Potência"), "RL_UI_Head", UI.COL_DARK, 24)
    p.sHP = UI.Slider(p, L("Potência extra enquanto o P2P está ligado (HP)"), 1, 300, RL.cvP2PHP:GetInt(), function() SendP2PCfg(p) end)

    local note = UI.Lbl(p, "", "RL_UI_Text", UI.COL_DIM, 96)
    note:DockMargin(0, 10, 0, 0)
    note:SetWrap(true)
    p.note = note

    p.chkOn:SetValue(RL.cvP2PEnabled:GetBool())      -- o checkbox nasce marcado conforme o servidor
    p.RLUpdating = false

    p.RLRefresh = function()
        if CurTime() - (p.RLLastEdit or 0) > 1.5 then
            p.RLUpdating = true
            local function Sync(slider, value)
                if math.abs(slider:GetValue() - value) > 0.05 then slider:SetValue(value) end
            end
            Sync(p.sCount, RL.cvP2PCount:GetInt())
            Sync(p.sDur,   RL.cvP2PDuration:GetInt())
            Sync(p.sCool,  RL.cvP2PCooldown:GetInt())
            Sync(p.sHP,    RL.cvP2PHP:GetInt())
            if p.chkOn:GetChecked() ~= RL.cvP2PEnabled:GetBool() then p.chkOn:SetValue(RL.cvP2PEnabled:GetBool()) end
            p.RLUpdating = false
        end

        local key = input.GetKeyName(RL.cvP2PKey:GetInt()) or "?"
        p.note:SetText(L("O piloto liga e desliga o P2P com a tecla  %s  (cada um escolhe a sua em Opções) ou com  rl_p2p  no console. Desligar antes do fim também conta como um uso. O P2P não funciona no pitlane nem durante o pit stop. A potência extra soma esses HP ao motor do carro (a conta de HP é a do simfphys) e respeita o limitador de giro. O botão PUSH da HUD acende enquanto o P2P está ligado; o número ao lado é quantos P2P ainda restam.",
            string.upper(key)))
        p.note:SetTextColor(UI.COL_DIM)
    end

    return p, L("Push to Pass"), "icon16/lightning.png"
end
