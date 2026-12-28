-- =====================================================================
--  sv_p2p.lua  -  Push to Pass (somente servidor)
--
--  Como funciona:
--    * o piloto aperta a tecla do P2P (padrão P, ou o comando  rl_p2p ) com o carro em corrida;
--    * durante rl_p2p_duration segundos o motor ganha rl_p2p_hp cavalos a mais;
--    * ele pode desligar antes do fim apertando a tecla de novo (o P2P conta como usado);
--    * cada piloto tem rl_p2p_count usos por corrida; depois de usar, só liga de novo
--      rl_p2p_cooldown segundos DEPOIS que o P2P terminou;
--    * no pitlane e durante o pit stop o P2P não liga e, se estava ligado, fica suspenso (o tempo continua correndo).
--
--  Tudo que mexe no carro usa o simfphys:
--    * a potência extra é a conta de HP do próprio simfphys (simfphys.BuildVehicleInfo, a mesma do editor de veículos):
--      o torque do motor é multiplicado por  1 + HP_extra / HP_do_carro.  Isso passa pelo câmbio, pelo limitador de
--      giro e pela tração das rodas, como qualquer torque do motor (veja SimulateWheels em sv_pit.lua);
--    * a HUD (cl_simfphys_racehud) lê as variáveis de rede do jogador:
--          SimHUD_PushActive  (bool)  -> acende o botão PUSH
--          SimHUD_PushValue   (int)   -> número ao lado do raio: P2P que ainda restam
--          SimHUD_PushLocked  (bool)  -> não dá para usar agora (recarga, acabaram, pitlane, fora da corrida)
-- =====================================================================
local S = RL.State
local Notify = RL.Notify
local Msg = RL.M          -- mensagens traduzíveis (sh_lang.lua)

util.AddNetworkString("RL_P2P")        -- piloto -> servidor: apertou a tecla do P2P (liga/desliga)

local MIN_ON      = 0.6      -- depois de ligar, só aceita desligar após este tempo (tecla "quicando")
local FALLBACK_HP = 150      -- se o simfphys não informar a potência do carro

local NW_ACTIVE, NW_VALUE, NW_LOCKED = "SimHUD_PushActive", "SimHUD_PushValue", "SimHUD_PushLocked"

-- ------------------------------------------------------------------ potência
-- Potência máxima do carro em HP, pela conta do simfphys (a do "Peak Power" do editor de veículos).
function RL.P2PCarHP(car)
    local ok, data = pcall(function()
        if simfphys and isfunction(simfphys.BuildVehicleInfo) then return simfphys.BuildVehicleInfo(car) end
    end)
    local hp = ok and istable(data) and tonumber(data.horsepower) or nil
    if hp and hp >= 1 then return hp end
    return FALLBACK_HP
end

-- Fração de torque a somar para o carro ganhar "extra" HP (0,07 = +7% de torque). Limitada a +100%.
function RL.P2PBoostFraction(car, extraHP)
    extraHP = tonumber(extraHP) or RL.cvP2PHP:GetFloat()
    return math.Clamp(extraHP / RL.P2PCarHP(car), 0, 1)
end

-- ------------------------------------------------------------------ estado de cada piloto (r.p2p)
local function NewState()
    return {
        used = 0,          -- quantos P2P já foram ligados nesta corrida
        on = false,        -- ligado agora?
        tOn = 0, tEnd = 0, -- quando ligou / quando acaba
        readyAt = 0,       -- a partir de quando pode ligar de novo
        frac = 0,          -- fração de torque extra (calculada ao ligar)
        car = nil,         -- carro em que ligou
        nw = {},           -- último valor enviado à HUD (só reenvia o que mudou)
    }
end

function RL.P2PReset(r) r.p2p = NewState() end

local function PushNW(r, p, active, value, locked)
    local ply = r.ply
    if not IsValid(ply) then return end
    local nw = p.nw
    if nw.a ~= active then ply:SetNWBool(NW_ACTIVE, active) nw.a = active end
    if nw.v ~= value  then ply:SetNWInt(NW_VALUE, value) nw.v = value end
    if nw.l ~= locked then ply:SetNWBool(NW_LOCKED, locked) nw.l = locked end
end

-- Fim de um P2P (tempo acabou, o piloto desligou, saiu do carro, a corrida acabou...): começa a recarga.
local function EndPush(r, p, now, quiet)
    p.on = false
    p.readyAt = now + RL.cvP2PCooldown:GetFloat()
    local car = p.car
    p.car = nil
    if IsValid(car) and not quiet then car:EmitSound("buttons/blip1.wav", 65, 70) end
end

local function FmtWait(secs)
    secs = math.max(math.ceil(secs), 1)
    if secs >= 60 then return string.format("%d:%02d", math.floor(secs / 60), secs % 60) end
    return secs .. " s"          -- (sem palavras: igual em todos os idiomas)
end

local function Left(p) return math.max(RL.cvP2PCount:GetInt() - p.used, 0) end

-- ------------------------------------------------------------------ passo de cada piloto (chamado por PitStep, 20x/s)
-- car = carro simfphys que o piloto dirige (ou nil); racing = está em corrida.
-- Retorna a fração de torque extra a aplicar no carro agora (ou nil).
local function Step(r, car, now, racing)
    local p = r.p2p
    if not p then p = NewState() r.p2p = p end

    local enabled = RL.cvP2PEnabled:GetBool()

    if p.on and (not (enabled and racing and car and car == p.car) or now >= p.tEnd) then
        EndPush(r, p, now)
    end

    local left = Left(p)
    local inRace = enabled and (RL.Phase == S.COUNTDOWN or RL.Phase == S.RACING) and not r.finished and not r.dnf
    local blocked = r.inPit or r.svc ~= nil
    local canUse = enabled and racing and car ~= nil and left > 0 and now >= p.readyAt and not blocked

    PushNW(r, p, p.on, inRace and left or 0, not p.on and not canUse)

    if p.on and not blocked then return p.frac end
    return nil
end

local nextErr = 0
function RL.P2PTick(r, car, now, racing)
    local ok, boost = pcall(Step, r, car, now, racing)
    if ok then return boost end
    if now >= nextErr then
        nextErr = now + 5
        ErrorNoHalt("[Race League] Push to Pass error: " .. tostring(boost) .. "\n")
    end
    return nil
end

-- Fim da corrida / nova corrida: desliga tudo e limpa a HUD do piloto.
function RL.P2PClear(r)
    local p = r.p2p or NewState()
    r.p2p = p
    p.on, p.car = false, nil
    PushNW(r, p, false, 0, true)
end

-- ------------------------------------------------------------------ o piloto apertou a tecla
function RL.P2PToggle(ply)
    if not IsValid(ply) then return end

    local r = RL.RacerOf[ply]
    if not r then
        Notify(ply, Msg("Você não está inscrito na corrida."), 3)
        return
    end
    local p = r.p2p
    if not p then p = NewState() r.p2p = p end
    local now = CurTime()

    -- ligado: a tecla desliga (o P2P continua contando como usado)
    if p.on then
        if now - p.tOn >= MIN_ON then EndPush(r, p, now) end
        return
    end

    if not RL.cvP2PEnabled:GetBool() then
        Notify(ply, Msg("O Push to Pass está desligado."), 3)
        return
    end
    if RL.Phase ~= S.RACING then
        Notify(ply, Msg("O Push to Pass só funciona durante a corrida."), 3)
        return
    end
    if r.finished or r.dnf then return end

    local car = r.car
    if not IsValid(car) then
        Notify(ply, Msg("Entre no carro para usar o Push to Pass."), 3)
        return
    end
    if r.inPit or r.svc then
        Notify(ply, Msg("O Push to Pass não funciona no pitlane."), 3)
        return
    end
    if Left(p) <= 0 then
        Notify(ply, Msg("Você já usou os %d Push to Pass da corrida.", RL.cvP2PCount:GetInt()), 3)
        return
    end
    if now < p.readyAt then
        Notify(ply, Msg("Push to Pass em recarga: faltam %s.", FmtWait(p.readyAt - now)), 3)
        return
    end

    p.used = p.used + 1
    p.on, p.tOn, p.tEnd, p.car = true, now, now + RL.cvP2PDuration:GetFloat(), car
    p.frac = RL.P2PBoostFraction(car)
    car:EmitSound("buttons/blip1.wav", 65, 150)
end

net.Receive("RL_P2P", function(_, ply)
    if not IsValid(ply) then return end
    local now = CurTime()
    if (ply.RL_NextP2P or 0) > now then return end
    ply.RL_NextP2P = now + 0.15
    RL.P2PToggle(ply)
end)

-- Para quem prefere um bind:   bind x rl_p2p
concommand.Add("rl_p2p", function(ply) RL.P2PToggle(ply) end)

-- ------------------------------------------------------------------ ajustes (aba "Push to Pass", admin)
-- Lê a mensagem na mesma ordem em que o cliente escreve.
function RL.P2PConfigure(ply)
    local enabled  = net.ReadBool()
    local count    = net.ReadUInt(7)
    local duration = net.ReadUInt(7)
    local cooldown = net.ReadUInt(10)
    local hp       = net.ReadUInt(9)

    RL.cvP2PEnabled:SetBool(enabled)
    RL.cvP2PCount:SetInt(math.Clamp(count, 1, 99))
    RL.cvP2PDuration:SetInt(math.Clamp(duration, 1, 120))
    RL.cvP2PCooldown:SetInt(math.Clamp(cooldown, 0, 600))
    RL.cvP2PHP:SetInt(math.Clamp(hp, 1, 300))
end
