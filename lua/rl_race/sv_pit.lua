-- =====================================================================
--  sv_pit.lua  -  pitlane, fileira de pit, pit stop e desgaste dos pneus (somente servidor)
--
--  Tudo que mexe no carro usa o simfphys:
--    * aderência por pneu  -> ENT:WheelOnGround() (multiplica "SurfaceMul_<roda>", que o simfphys usa como tração da roda)
--    * limitador do pitlane e trava do pit stop -> ENT:SimulateWheels() (corta o torque e aplica freio/freio de mão)
--    * combustível e conserto -> SetFuel / SetCurHealth / SetDamaged, as mesmas funções do simfphys
-- =====================================================================
local S, A = RL.State, RL.Action
local K, I = RL.PitKind, RL.PitItem
local Notify, Say = RL.Notify, RL.Say
local Msg = RL.M          -- mensagens traduzíveis (sh_lang.lua)

util.AddNetworkString("RL_PitState")   -- servidor -> piloto : pneus, plano e andamento do pit stop
util.AddNetworkString("RL_PitPlan")    -- piloto  -> servidor: o que ele quer fazer no próximo pit stop
util.AddNetworkString("RL_PitOpen")    -- servidor -> piloto : abre/fecha o menu de pit (comando de chat !pit)
util.AddNetworkString("RL_PitRow")     -- servidor -> todos  : quem ocupa cada vaga da fileira de pit (ordem das vagas)

local TICK       = 0.05    -- o pit é atualizado 20x por segundo
local STALE      = 0.6     -- as ordens gravadas no carro expiram se o servidor parar de renová-las (segurança)
local STOP_SPEED = 10 / RL.UpsToKmh   -- ~10 km/h (unidades/s): abaixo disso o carro conta como "parado" na vaga

local DT_STOP_GRACE = 2          -- s parado no pitlane durante um drive-through: acima disso a passagem não vale

local function Locked() return RL.Phase == S.COUNTDOWN or RL.Phase == S.RACING end

-- ------------------------------------------------------------------ zonas (entidades rl_pitzone)
RL.PitInfo  = RL.PitInfo or {}
-- Ordem das vagas da fileira: { {key = RL.PlayerKey, name = apelido}, ... } (vaga 1 primeiro).
-- Cada piloto inscrito ganha uma vaga; quem entra depois vai para o fim; o admin reordena no menu (aba Pit).
RL.PitOrder = RL.PitOrder or {}

local lastRowSig

local function SendRow(target)
    local n = math.min(#RL.PitOrder, 63)
    net.Start("RL_PitRow")
    net.WriteUInt(n, 6)
    for i = 1, n do
        local e = RL.PitOrder[i]
        net.WriteString(e.key)
        net.WriteString(e.name)
    end
    if target then net.Send(target) else net.Broadcast() end
end

-- Atualiza o número de vagas da entidade e avisa os clientes quando a ordem mudou.
function RL.PitPublish(force)
    local parts = {}
    for i, e in ipairs(RL.PitOrder) do parts[i] = e.key .. "\t" .. e.name end
    local sig = table.concat(parts, "\n")

    local row = RL.PitInfo.row
    if IsValid(row) and row:GetSlots() ~= #RL.PitOrder then row:SetSlots(#RL.PitOrder) end

    if sig ~= lastRowSig or force then
        lastRowSig = sig
        SendRow(nil)
    end
end

-- Mantém a ordem das vagas igual aos pilotos inscritos: quem chegou ganha a próxima vaga livre (no fim).
-- Quem saiu perde a vaga, exceto durante a contagem e a corrida: aí a vaga fica reservada para ninguém ter a sua
-- vaga deslocada no meio da prova (compact = true ignora isso; usado quando a corrida começa).
function RL.PitReconcile(compact)
    local order = RL.PitOrder
    local present = {}
    for _, r in ipairs(RL.Racers) do present[r.key] = r end

    if compact or not Locked() then
        for i = #order, 1, -1 do
            if not present[order[i].key] then table.remove(order, i) end
        end
    end

    local have = {}
    for _, e in ipairs(order) do have[e.key] = e end

    local fresh = {}
    for _, r in ipairs(RL.Racers) do
        if not have[r.key] then fresh[#fresh + 1] = r end
    end
    table.sort(fresh, function(a, b) return (a.uid or 0) < (b.uid or 0) end)     -- quem conectou primeiro fica na frente
    for _, r in ipairs(fresh) do order[#order + 1] = { key = r.key, name = r.name or "" } end

    for _, e in ipairs(order) do
        local r = present[e.key]
        if r then e.name = r.name or e.name end
    end

    RL.PitPublish()
end

-- Número da vaga (1..N) do piloto com essa chave, ou nil.
function RL.PitSlotOf(key)
    for i, e in ipairs(RL.PitOrder) do
        if e.key == key then return i end
    end
end

-- Reconstrói o cache: entrada, saída e fileira.
function RL.PitRefresh(compact)
    local info = {}
    for _, e in ipairs(ents.FindByClass("rl_pitzone")) do
        local k = e:GetKind()
        if k == K.ENTRY then info.entry = e
        elseif k == K.EXIT then info.exit = e
        elseif k == K.ROW then info.row = e end
    end
    RL.PitInfo = info
    RL.PitReconcile(compact == true)
    return info
end

-- Cria (ou move, se já existir) uma zona. Entrada, saída e fileira são únicas.
function RL.SpawnPitZone(kind, pos, ang, w, h)
    local e
    for _, old in ipairs(ents.FindByClass("rl_pitzone")) do
        if old:GetKind() == kind then e = old break end
    end
    if not IsValid(e) then
        e = ents.Create("rl_pitzone")
        if not IsValid(e) then return end
        e:Spawn()
    end
    e:SetPos(pos)
    e:SetAngles(ang)
    e:SetKind(kind)
    e:SetGateWidth(w or 700)
    e:SetGateHeight(h or 400)
    return e
end

-- Persistência: as zonas vão junto com a pista (layout_<mapa>.json, campo "pit").
-- A ordem das vagas NÃO é salva (depende de quem está inscrito); o tamanho das vagas fica nas convars rl_pit_slot_*.
function RL.PitSaveData()
    local out = {}
    for _, e in ipairs(ents.FindByClass("rl_pitzone")) do
        local p, a = e:GetPos(), e:GetAngles()
        out[#out + 1] = {
            k = e:GetKind(), x = p.x, y = p.y, z = p.z, yaw = a.y,
            w = e:GetGateWidth(), h = e:GetGateHeight(),
            row = (e:GetKind() == K.ROW) and 1 or nil,      -- marca a fileira nova (as antigas áreas por piloto também eram "k = 3")
        }
    end
    return out
end

function RL.PitLoadData(list)
    local legacy = 0
    for _, c in ipairs(istable(list) and list or {}) do
        local kind = tonumber(c.k)
        if kind and kind >= K.ENTRY and kind <= K.ROW and tonumber(c.x) and tonumber(c.y) and tonumber(c.z) then
            if kind == K.ROW and not c.row then
                legacy = legacy + 1                       -- área individual de um piloto (formato antigo): não vale mais
            else
                RL.SpawnPitZone(kind, Vector(c.x, c.y, c.z), Angle(0, tonumber(c.yaw) or 0, 0), tonumber(c.w), tonumber(c.h))
            end
        end
    end
    if legacy > 0 then
        print("[Race League] " .. legacy .. " old pit area(s), one per driver, were ignored: " ..
            "create the pit row in the menu (Pit tab).")
    end
    RL.PitRefresh()
end

-- Quem acabou de entrar precisa saber a ordem das vagas.
hook.Add("PlayerInitialSpawn", "RL_PitRowSend", function(ply)
    timer.Simple(3, function()
        if IsValid(ply) then SendRow(ply) end
    end)
end)

-- ------------------------------------------------------------------ edição (admin)
-- Usado pelo menu (aba Pit): entrega a ferramenta já no modo certo.
function RL.PitGiveTool(ply, kind)
    if kind < K.ENTRY or kind > K.ROW then return end
    RL.GiveTool(ply, kind)
end

-- Chamado pela ferramenta no 2º clique.
function RL.CreatePitZone(ply, kind, a, b)
    if RL.TrackLocked(ply) then return false end

    local e
    if kind == K.ENTRY or kind == K.EXIT then
        local g, err = RL.GateFromPoints(a, b, ply:EyePos(), ply:GetAimVector(), RL.cvGateHeight:GetInt())
        if not g then
            Notify(ply, err, 3)
            return false
        end
        e = RL.SpawnPitZone(kind, g.center, Angle(0, g.yaw, 0), g.width, g.height)
        if kind == K.ENTRY then
            Notify(ply, Msg("Entrada do pitlane criada  (%d x %d).", g.width, g.height), 2)
        else
            Notify(ply, Msg("Saída do pitlane criada  (%d x %d).", g.width, g.height), 2)
        end
    elseif kind == K.ROW then
        RL.PitReconcile()
        local n = #RL.PitOrder
        local row, err = RL.PitRowFromPoints(a, b, n)
        if not row then
            Notify(ply, err, 3)
            return false
        end
        e = RL.SpawnPitZone(K.ROW, row.start, Angle(0, row.yaw, 0), row.width, RL.PitBoxHeight)
        local L, W = math.floor(row.length + 0.5), math.floor(row.width + 0.5)
        if n > 0 then
            Notify(ply, Msg("Fileira de pit criada: %d vagas  (%d x %d).", n, L, W), 2)
        else
            Notify(ply, Msg("Fileira de pit criada (%d x %d). Ela cresce quando os pilotos se inscreverem.", L, W), 2)
        end
    else
        return false
    end

    if not IsValid(e) then return false end
    RL.PitRefresh()
    RL.SaveLayoutSoon()
    return true
end

-- Sobe (down = false) ou desce (down = true) o piloto da vaga idx na ordem da fileira: ele troca de vaga com o vizinho.
function RL.PitMoveSlot(ply, idx, down)
    if RL.TrackLocked(ply) then return false end
    RL.PitReconcile()
    local order = RL.PitOrder
    local j = down and idx + 1 or idx - 1
    if not order[idx] or not order[j] then return false end
    order[idx], order[j] = order[j], order[idx]
    RL.PitPublish()
    return true
end

local function ZoneFromIndex(idx)
    local e = Entity(idx)
    if IsValid(e) and e:GetClass() == "rl_pitzone" then return e end
end

function RL.PitRemove(ply, idx)
    if RL.TrackLocked(ply) then return end
    local e = ZoneFromIndex(idx)
    if not e then return end
    e:Remove()
    RL.SaveLayoutSoon()
    timer.Simple(0.2, RL.PitRefresh)
    Notify(ply, Msg("Zona de pit removida."), 1)
end

-- Vira a entrada/saída do pitlane 180 graus (se a ferramenta escolheu o sentido errado).
function RL.PitFlip(ply, idx)
    if RL.TrackLocked(ply) then return end
    local e = ZoneFromIndex(idx)
    if not e or e:GetKind() == K.ROW then return end
    e:SetAngles(Angle(0, e:GetAngles().y + 180, 0))
    RL.SaveLayoutSoon()
    Notify(ply, Msg("Sentido invertido."), 1)
end

-- Ajustes do pit (aba "Ajustes de Pit"). Lê a mensagem na mesma ordem em que o cliente escreve.
function RL.PitConfigure(ply)
    local speed  = net.ReadUInt(8)
    local tire   = net.ReadUInt(10) / 10
    local fuel   = net.ReadUInt(10) / 10
    local repair = net.ReadUInt(10) / 10
    local wear   = net.ReadBool()
    local life   = net.ReadUInt(6)
    local grip   = net.ReadUInt(7)
    local slotLen = net.ReadUInt(10)
    local slotWid = net.ReadUInt(10)
    local slotGap = net.ReadUInt(10)
    local dtLaps  = net.ReadUInt(4)
    local dtTime  = net.ReadUInt(7)

    RL.cvDtLaps:SetInt(math.Clamp(dtLaps, 0, 10))
    RL.cvDtTime:SetInt(math.Clamp(dtTime, 0, 120))
    RL.cvPitSpeed:SetInt(math.Clamp(speed, 20, 200))
    RL.cvPitTireTime:SetFloat(math.Clamp(tire, 0.5, 30))
    RL.cvPitFuelTime:SetFloat(math.Clamp(fuel, 0, 60))
    RL.cvPitRepairTime:SetFloat(math.Clamp(repair, 0, 60))
    RL.cvTireWear:SetBool(wear)
    RL.cvTireLife:SetInt(math.Clamp(life, 1, 60))
    RL.cvTireMinGrip:SetInt(math.Clamp(grip, 20, 95))

    -- tamanho das vagas: não muda durante a prova (as vagas dos pilotos andariam de lugar)
    slotLen, slotWid, slotGap = math.Clamp(slotLen, 100, 600), math.Clamp(slotWid, 100, 600), math.Clamp(slotGap, 0, 200)
    local len, wid, gap = RL.PitSlotSizes()
    if slotLen ~= len or slotWid ~= wid or slotGap ~= gap then
        if Locked() then
            Notify(ply, Msg("O tamanho das vagas não muda durante a corrida."), 3)
        else
            RL.cvPitSlotLen:SetInt(slotLen)
            RL.cvPitSlotWid:SetInt(slotWid)
            RL.cvPitSlotGap:SetInt(slotGap)
        end
    end
end

concommand.Add("rl_pit_clear", function(ply)
    if not (IsValid(ply) and ply:IsAdmin()) then return end
    if RL.TrackLocked(ply) then return end
    for _, e in ipairs(ents.FindByClass("rl_pitzone")) do e:Remove() end
    RL.SaveLayoutSoon()
    timer.Simple(0.2, RL.PitRefresh)
    Notify(ply, Msg("Todas as zonas de pit foram apagadas."), 1)
end)

-- ------------------------------------------------------------------ o carro (simfphys)
-- Troca, só neste carro, duas funções do simfphys por versões que consultam as "ordens" gravadas aqui
-- (car.RL_Grip, car.RL_Limit, car.RL_Hold e car.RL_Boost, do Push to Pass em sv_p2p.lua). Sem ordens, o carro se comporta como sempre.
local function HookCar(car)
    if car.RL_Hooked then return true end
    if not (isfunction(car.WheelOnGround) and isfunction(car.SimulateWheels)) then return false end
    car.RL_Hooked = true

    local origGround, origWheels = car.WheelOnGround, car.SimulateWheels

    -- O simfphys recalcula a tração de cada roda a cada 0,15 s (SurfaceMul = superfície x dano). Multiplicamos o
    -- resultado pelo desgaste do pneu: é por esse número que o simfphys limita a força lateral e a de tração.
    car.WheelOnGround = function(self, ...)
        local a, b, c = origGround(self, ...)
        local grip = self.RL_Grip
        if grip and CurTime() - (self.RL_T or 0) < STALE then
            local vd = self.VehicleData
            if vd then
                for i = 1, 6 do
                    local key = "SurfaceMul_" .. i
                    if grip[i] and vd[key] then vd[key] = vd[key] * grip[i] end
                end
            end
        end
        return a, b, c
    end

    -- Chamada a cada passo da simulação, logo depois de o simfphys calcular torque e freio e antes de usá-los nas rodas.
    car.SimulateWheels = function(self, k_clutch, ...)
        if CurTime() - (self.RL_T or 0) < STALE then
            -- Push to Pass: mais torque no motor (só para frente). Vem antes da trava e do limitador: eles sempre vencem.
            local boost = self.RL_Boost
            if boost and boost > 0 and self.EngineTorque and self.EngineTorque > 0 then
                self.EngineTorque = self.EngineTorque * (1 + boost)
            end
            if self.RL_Hold then
                -- pit stop em andamento: carro parado (sem motor, freio e freio de mão no máximo)
                k_clutch = 1
                self.EngineTorque = 0
                self.Brake = self:GetBrakePower()
                local hb = self.HandBrakePower
                self.HandBrake = (hb and hb > 0) and hb or (self:GetMaxTraction() + 20)
            elseif self.RL_Limit then
                -- limitador do pitlane: o torque some aos poucos perto do limite e, passando dele, o carro freia
                local lim = self.RL_Limit
                local spd = self.Vel and self.Vel:Length() or self:GetVelocity():Length()
                if self.EngineTorque then
                    self.EngineTorque = self.EngineTorque * math.Clamp((lim - spd) / (lim * 0.08), 0, 1)
                end
                local over = spd - lim
                if over > 0 then
                    local cap = math.min(self:GetBrakePower(), self:GetMaxTraction() * 1.2)
                    self.Brake = math.max(self.Brake or 0, cap * math.Clamp(over / (lim * 0.2 + 100), 0, 1))
                end
            end
        end
        return origWheels(self, k_clutch, ...)
    end

    return true
end

local function ReleaseCar(car)
    if IsValid(car) then car.RL_Grip, car.RL_Limit, car.RL_Hold, car.RL_Boost = nil, nil, nil, nil end
end

-- Combustível que falta, em segundos de reabastecimento. -1 = não precisa (tanque cheio ou combustível desligado).
local function FuelSecs(car)
    if not (simfphys and simfphys.Fuel) then return -1 end
    if not (isfunction(car.GetMaxFuel) and isfunction(car.GetFuel)) then return -1 end
    local mx = car:GetMaxFuel()
    if mx <= 0 then return -1 end
    local miss = 1 - car:GetFuel() / mx
    if miss < 0.01 then return -1 end
    return RL.cvPitFuelTime:GetFloat() * math.Clamp(miss, 0, 1)
end

-- Tempo para consertar: proporcional à vida que falta + o tempo de um pneu por roda danificada. -1 = nada a consertar.
local function RepairSecs(car)
    if not isfunction(car.GetMaxHealth) then return -1 end
    local mx = car:GetMaxHealth()
    local miss = (mx > 0) and (1 - car:GetCurHealth() / mx) or 0
    local damaged = 0
    if istable(car.Wheels) then
        for _, w in pairs(car.Wheels) do
            if IsValid(w) and w:GetDamaged() then damaged = damaged + 1 end
        end
    end
    local burning = car:OnFire() or car:OnSmoke()
    if miss < 0.01 and damaged == 0 and not burning then return -1 end
    return RL.cvPitRepairTime:GetFloat() * math.Clamp(miss, 0, 1) + damaged * RL.cvPitTireTime:GetFloat()
end

-- Conserto completo: o mesmo que a ferramenta de reparo do simfphys faz, de uma vez.
local function RepairCar(car)
    car:SetCurHealth(car:GetMaxHealth())
    car:SetOnFire(false)
    car:SetOnSmoke(false)

    if util.NetworkStringToID("simfphys_lightsfixall") ~= 0 then       -- conserta os faróis (efeito visual)
        net.Start("simfphys_lightsfixall")
        net.WriteEntity(car)
        net.Broadcast()
    end
    if isfunction(car.OnRepaired) then car:OnRepaired() end
    hook.Run("simfphysOnRepaired", car)

    if istable(car.Wheels) then
        for _, w in pairs(car.Wheels) do
            if IsValid(w) and w:GetDamaged() then w:SetDamaged(false) end
        end
    end
end

-- ------------------------------------------------------------------ pilotos: pneus, pitlane e pit stop
local function ResetRacer(r)
    r.tire    = { 1, 1, 1, 1 }
    r.inPit   = false
    r.pits    = 0
    r.pitTime = 0
    r.svc     = nil
    r.tireT   = nil
    r.dtDue, r.dtRun, r.dtStop = {}, false, nil    -- drive-throughs pendentes (começam zerados)
    if RL.P2PReset then RL.P2PReset(r) end        -- Push to Pass: usos zerados (sv_p2p.lua)
end

function RL.PitBegin()
    RL.PitRefresh(true)              -- a fila de vagas fica igual aos pilotos que largam
    for _, r in ipairs(RL.Racers) do
        ResetRacer(r)
        RL.SendPitState(r)
    end
end

-- Fim da corrida / nova corrida: solta todos os carros.
function RL.PitClearAll()
    for _, r in ipairs(RL.Racers) do
        ReleaseCar(r.car)
        r.car, r.svc, r.inPit, r.tireT = nil, nil, false, nil
        r.dtRun, r.dtStop = false, nil
        if RL.P2PClear then RL.P2PClear(r) end    -- desliga o Push to Pass e limpa a HUD do piloto
    end
end

-- ------------------------------------------------------------------ drive-through
-- Punição que o piloto cumpre PASSANDO PELO PITLANE: entra pela entrada, anda no limite de velocidade e sai pela saída,
-- sem parar (e sem pit stop: enquanto houver drive-through pendente a vaga não atende ninguém). Cada passagem válida
-- cumpre UMA punição. r.dtDue = lista de prazos (volta em que a punição vence; 0 = sem prazo), do mais antigo ao mais novo.
local function LapsDone(r) return math.floor((r.checks or 0) / math.max(RL.NumCP or 1, 1)) end

local function DtList(r)
    r.dtDue = r.dtDue or {}
    return r.dtDue
end

-- Voltas que restam para o drive-through mais antigo (nil = sem nenhum, -1 = sem prazo).
function RL.DtLapsLeft(r)
    local first = DtList(r)[1]
    if not first then return nil end
    if first == 0 then return -1 end
    return math.max(first - LapsDone(r), 0)
end

-- Nova punição de drive-through (chamada por RL.Penalize). Retorna true/false, "motivo".
function RL.DriveThroughAdd(r)
    local list = DtList(r)
    if #list >= RL.MaxDriveThrough then return false, Msg("já tem %d drive-throughs pendentes.", RL.MaxDriveThrough) end
    local laps = RL.cvDtLaps:GetInt()
    list[#list + 1] = (laps > 0) and (LapsDone(r) + laps) or 0
    return true
end

local function ServeDriveThrough(r)
    local list = DtList(r)
    table.remove(list, 1)
    r.dtRun, r.dtStop = false, nil
    RL.NeedsRefresh = true
    if #list > 0 then
        if #list == 1 then
            Say(Msg("%s cumpriu um drive-through (ainda tem 1 pendente).", r.name))
            Notify(r.ply, Msg("DRIVE-THROUGH CUMPRIDO. Ainda falta 1."), 3)
        else
            Say(Msg("%s cumpriu um drive-through (ainda tem %d pendentes).", r.name, #list))
            Notify(r.ply, Msg("DRIVE-THROUGH CUMPRIDO. Ainda faltam %d.", #list), 3)
        end
    else
        Say(Msg("%s cumpriu o drive-through.", r.name))
        Notify(r.ply, Msg("DRIVE-THROUGH CUMPRIDO. Pit stop liberado."), 3)
    end
    RL.SendPitState(r)
end

-- O drive-through não vale: vira tempo no resultado final.
local function ExpireDriveThrough(r, why)
    local list = DtList(r)
    table.remove(list, 1)
    local secs = RL.cvDtTime:GetInt()
    if secs > 0 then
        r.penTime = math.min((r.penTime or 0) + secs, 3600)
        Say(Msg("%s não cumpriu o drive-through %s: +%ds no tempo final.", r.name, why, secs))
        Notify(r.ply, Msg("Drive-through não cumprido: +%ds no seu tempo final.", secs), 3)
    else
        Say(Msg("%s não cumpriu o drive-through %s.", r.name, why))
        Notify(r.ply, Msg("Drive-through não cumprido (sem tempo extra)."), 3)
    end
    RL.NeedsRefresh = true
end

-- Chamada no fim de cada volta (sv_race.lua, OnCross). done = o piloto acabou de terminar a corrida:
-- tudo que ainda estava pendente vira tempo. Fora isso, vence o que passou do prazo (a menos que ele esteja
-- no meio da passagem: a linha de chegada costuma ficar dentro do pitlane).
function RL.DtLapDone(r, lapNo, done)
    local list = DtList(r)
    if #list == 0 then return end
    if done then
        while #list > 0 do ExpireDriveThrough(r, Msg("até o fim da corrida")) end
        r.dtRun = false
        return
    end
    if r.dtRun then return end
    local changed = false
    while list[1] and list[1] > 0 and lapNo >= list[1] do
        ExpireDriveThrough(r, Msg("no prazo"))
        changed = true
    end
    if changed then RL.SendPitState(r) end
end

-- Chamada pelo rastreamento de checkpoints (sv_race.lua, TrackRacer) com a posição anterior e a atual do piloto.
function RL.PitTrack(r, prev, pos)
    local info = RL.PitInfo
    local entry, exit = info.entry, info.exit
    if not (IsValid(entry) and IsValid(exit)) then
        r.inPit = false          -- sem entrada E saída definidas não existe pitlane
        r.dtRun = false
        return
    end

    local dir = RL.GateCrossing(entry, prev, pos)
    if dir == 1 and not r.inPit then
        r.inPit = true
        Notify(r.ply, Msg("PITLANE  -  limite de %d km/h", RL.cvPitSpeed:GetInt()), 1)
        if #DtList(r) > 0 then
            r.dtRun, r.dtStop = true, nil
            Notify(r.ply, Msg("DRIVE-THROUGH: passe pelo pitlane SEM PARAR até a saída."), 3)
            RL.SendPitState(r)
        end
    elseif dir == -1 and r.inPit then
        r.inPit = false
        r.dtRun = false          -- voltou para a pista pela entrada: a passagem não conta
    end

    dir = RL.GateCrossing(exit, prev, pos)
    if dir == 1 and r.inPit then
        r.inPit = false
        Notify(r.ply, Msg("Saindo do pitlane."), 1)
        if r.dtRun and #DtList(r) > 0 then ServeDriveThrough(r) end
        r.dtRun = false
    elseif dir == -1 and not r.inPit then
        r.inPit = true
    end
end

-- Desgaste: cresce com a velocidade e, principalmente, com o escorregamento da roda (GetGripLoss, do simfphys).
-- Em ritmo normal de corrida (~1,2x 2000 u/s, ~10% de escorregamento) a taxa vale 1,0: o jogo de pneus dura rl_tire_life minutos.
local function WearTires(r, car, dt)
    if dt <= 0 or not istable(car.Wheels) then return end
    local speed = car:GetVelocity():Length()
    if speed < 40 then return end

    local life  = math.max(RL.cvTireLife:GetFloat(), 0.5) * 60
    local speedN = math.min(speed / 2000, 1.8)

    for i = 1, 4 do
        local w = car.Wheels[i]
        if IsValid(w) and w:GetOnGround() > 0 then
            local slip = math.Clamp(w:GetGripLoss(), 0, 1)
            local rate = 0.625 * speedN + 2.5 * slip
            r.tire[i] = math.max(r.tire[i] - rate * dt / life, 0)
        end
    end
end

local function CancelService(r)
    local svc = r.svc
    if not svc then return end
    r.plan = bit.band(r.plan, bit.bnot(svc.doneMask))          -- o que já foi feito sai do plano; o resto continua nele

    -- punição de tempo interrompida no meio: o tempo que ele já ficou parado conta; o que falta continua valendo
    local cur = svc.list[svc.i]
    if cur and cur.item == I.PENALTY then
        local served = math.Clamp(CurTime() - svc.tItem, 0, cur.secs)
        if served > 0 then
            r.penTime = math.max((r.penTime or 0) - served, 0)
            if r.penTime < 0.01 then r.penTime = 0 end
            RL.NeedsRefresh = true
        end
    end

    r.svc = nil
    if IsValid(r.car) then r.car.RL_Hold = nil end
    Notify(r.ply, Msg("Pit stop interrompido."), 3)
end

local function StartService(r, car, now)
    local fuelSecs, repairSecs = FuelSecs(car), RepairSecs(car)
    local list, total = RL.PitServiceList(r.plan, fuelSecs, repairSecs, r.penTime)

    if #list == 0 then
        r.plan = 0
        Notify(r.ply, Msg("Nada a fazer no pit: tanque cheio, carro inteiro e sem punição de tempo marcada."), 1)
        RL.SendPitState(r)
        return
    end

    r.svc = { list = list, i = 1, total = total, tStart = now, tItem = now, mask = r.plan, doneMask = 0 }
    car.RL_Hold = true
    Notify(r.ply, Msg("PIT STOP  -  %.1f s. Aguarde.", total), 4)
    RL.SendPitState(r)
end

local function ApplyItem(r, car, item, secs)
    if item == I.PENALTY then
        -- cumpriu a punição de tempo: ela sai do tempo final (se levou mais punição durante a espera, o resto fica)
        r.penTime = math.max((r.penTime or 0) - secs, 0)
        if r.penTime < 0.01 then r.penTime = 0 end
        RL.NeedsRefresh = true
        car:EmitSound("buttons/blip1.wav", 70, 110)
        Say(Msg("%s cumpriu %ds de punição no pit.", r.name, math.floor(secs + 0.5)))
        Notify(r.ply, Msg("Punição cumprida: -%ds no seu tempo final.", math.floor(secs + 0.5)), 3)
    elseif item <= 4 then
        r.tire[item] = 1
        car:EmitSound("ambient/machines/pneumatic_drill_" .. math.random(1, 4) .. ".wav", 70, 100)
    elseif item == I.FUEL then
        car:SetFuel(car:GetMaxFuel())
        car:EmitSound("buttons/blip1.wav", 70, 90)
    else
        RepairCar(car)
        car:EmitSound("buttons/blip1.wav", 70, 120)
    end
    r.svc.doneMask = bit.bor(r.svc.doneMask, bit.lshift(1, item - 1))
end

local function StepService(r, car, now)
    local svc = r.svc
    car.RL_Hold = true

    local advanced = false
    local cur = svc.list[svc.i]
    while cur and now - svc.tItem >= cur.secs do
        ApplyItem(r, car, cur.item, cur.secs)
        svc.tItem = svc.tItem + cur.secs
        svc.i = svc.i + 1
        cur = svc.list[svc.i]
        advanced = true
    end

    if not cur then
        local elapsed = now - svc.tStart
        r.plan    = bit.band(r.plan, bit.bnot(svc.mask))
        r.pits    = r.pits + 1
        r.pitTime = r.pitTime + elapsed
        r.svc     = nil
        car.RL_Hold = nil
        car:EmitSound("buttons/bell1.wav", 70, 100)
        Notify(r.ply, Msg("PIT STOP CONCLUÍDO  -  %.1f s. Pode sair!", elapsed), 2)
        RL.SendPitState(r)
    elseif advanced then
        RL.SendPitState(r)
    end
end

-- Pneus, limitador e serviço de um piloto (20x por segundo).
local function PitStep(r, now)
    local ply = r.ply

    local car
    if IsValid(ply) and ply:Alive() and isfunction(ply.IsDrivingSimfphys) and ply:IsDrivingSimfphys() then
        car = ply:GetSimfphys()
        if not IsValid(car) then car = nil end
    end
    if not (IsValid(ply) and ply:Alive()) then r.inPit, r.dtRun = false, false end

    if r.car ~= car then                       -- saiu do carro ou trocou de carro: solta o anterior
        ReleaseCar(r.car)
        r.car = car
        r.tireT = nil
        r.dtRun, r.dtStop = false, nil          -- sem o carro não há passagem válida
        if r.svc then CancelService(r) end
    end

    local racing = RL.Phase == S.RACING and not r.finished and not r.dnf
    local boost = RL.P2PTick and RL.P2PTick(r, car, now, racing) or nil      -- Push to Pass (sv_p2p.lua)
    if not racing then
        if r.svc then CancelService(r) end
        ReleaseCar(car)
        r.tireT = nil
        r.dtRun, r.dtStop = false, nil
        -- fora da corrida o menu de pit continua mostrando a situação do carro (planejamento na inscrição / contagem)
        if RL.Phase ~= S.FINISHED and now >= (r.nextState or 0) then
            r.nextState = now + 0.5
            RL.SendPitState(r)
        end
        return
    end
    if not car then return end
    if not HookCar(car) then return end

    car.RL_T = now
    local dt = r.tireT and math.min(now - r.tireT, 0.25) or 0
    r.tireT = now

    -- pneus: desgaste -> aderência de cada roda
    if RL.cvTireWear:GetBool() then
        WearTires(r, car, dt)
        local minGrip = RL.cvTireMinGrip:GetFloat() / 100
        local g = car.RL_Grip or {}
        for i = 1, 4 do g[i] = RL.TireGrip(r.tire[i], minGrip) end
        g[5], g[6] = g[3], g[4]                -- rodas extras de carros de 6 rodas
        car.RL_Grip = g
    else
        car.RL_Grip = nil
    end

    -- limitador de velocidade do pitlane
    car.RL_Limit = r.inPit and (RL.cvPitSpeed:GetFloat() / RL.UpsToKmh) or nil

    -- Push to Pass: torque extra enquanto estiver ligado (nil = sem ordem)
    car.RL_Boost = boost

    -- drive-through em andamento: parar no pitlane invalida a passagem (tolera DT_STOP_GRACE s, por causa de trânsito)
    if r.dtRun then
        if car:GetVelocity():Length() < STOP_SPEED then
            r.dtStop = r.dtStop or now
            if now - r.dtStop >= DT_STOP_GRACE then
                r.dtRun, r.dtStop = false, nil
                Notify(r.ply, Msg("Você parou no pitlane: a passagem não vale. Saia e passe de novo SEM PARAR."), 4)
            end
        else
            r.dtStop = nil
        end
    end

    -- pit stop: começa quando o carro está parado dentro da SUA vaga da fileira e há algo no plano
    if r.svc then
        StepService(r, car, now)
    else
        car.RL_Hold = nil
        local row, slot = RL.PitInfo.row, RL.PitSlotOf(r.key)
        if r.plan ~= 0 and IsValid(row) and slot and car:GetVelocity():Length() < STOP_SPEED
            and RL.PointInSlot(row, slot, car:WorldSpaceCenter()) then
            if #DtList(r) > 0 then
                -- drive-through pendente: nada de pit stop, só passar pelo pitlane e sair
                if now >= (r.dtWarnAt or 0) then
                    r.dtWarnAt = now + 5
                    Notify(r.ply, Msg("Drive-through pendente: o pit stop está BLOQUEADO. Passe pelo pitlane sem parar."), 4)
                end
            else
                StartService(r, car, now)
            end
        end
    end

    if now >= (r.nextState or 0) then
        r.nextState = now + 0.2
        RL.SendPitState(r)
    end
end

-- ------------------------------------------------------------------ sincronização com o piloto
function RL.SendPitState(r)
    local ply = r.ply
    if not IsValid(ply) then return end

    local car = r.car
    local carOk = IsValid(car) and isfunction(car.GetFuel)
    local fuelPct, healthPct, fuelSecs, repairSecs = 100, 100, -1, -1
    if carOk then
        local mf, mh = car:GetMaxFuel(), car:GetMaxHealth()
        fuelPct   = (mf > 0) and math.Clamp(math.floor(car:GetFuel() / mf * 100 + 0.5), 0, 100) or 100
        healthPct = (mh > 0) and math.Clamp(math.floor(car:GetCurHealth() / mh * 100 + 0.5), 0, 100) or 100
        fuelSecs, repairSecs = FuelSecs(car), RepairSecs(car)
    end

    local row = RL.PitInfo.row
    local slot = IsValid(row) and RL.PitSlotOf(r.key) or nil
    local hasBox = slot ~= nil
    local inBox = hasBox and carOk and RL.PointInSlot(row, slot, car:WorldSpaceCenter()) or false

    net.Start("RL_PitState")
    for i = 1, 4 do net.WriteUInt(math.Clamp(math.floor(r.tire[i] * 100 + 0.5), 0, 100), 7) end
    net.WriteUInt(r.plan, 7)
    net.WriteBool(r.inPit and true or false)
    net.WriteBool(hasBox)
    net.WriteBool(inBox)
    net.WriteUInt(math.min(slot or 0, 63), 6)
    net.WriteBool(simfphys ~= nil and simfphys.Fuel == true)
    net.WriteUInt(fuelPct, 7)
    net.WriteUInt(healthPct, 7)
    net.WriteFloat(fuelSecs)
    net.WriteFloat(repairSecs)
    net.WriteUInt(math.min(r.pits, 255), 8)
    net.WriteFloat(r.pitTime)

    -- punições que o pit trata: tempo a cumprir e drive-throughs pendentes
    local dtLeft = RL.DtLapsLeft(r)
    net.WriteFloat(r.penTime or 0)
    net.WriteUInt(math.min(#DtList(r), 7), 3)
    net.WriteUInt(dtLeft == nil and 0 or (dtLeft < 0 and 15 or math.min(dtLeft, 14)), 4)      -- 15 = sem prazo
    net.WriteBool(r.dtRun and true or false)

    local svc = r.svc
    net.WriteBool(svc ~= nil)
    if svc then
        local now = CurTime()
        local cur = svc.list[svc.i] or svc.list[#svc.list]
        net.WriteUInt(cur.item, 3)
        net.WriteFloat(math.max(svc.tItem + cur.secs - now, 0))
        net.WriteFloat(math.max(svc.total - (now - svc.tStart), 0))
        net.WriteFloat(svc.total)
    end
    net.Send(ply)
end

-- O piloto mexeu no plano do pit stop (menu M). Só vale durante a inscrição ou a corrida, e não durante o serviço.
net.Receive("RL_PitPlan", function(_, ply)
    if not IsValid(ply) then return end
    local now = CurTime()
    if (ply.RL_NextPlan or 0) > now then return end
    ply.RL_NextPlan = now + 0.08

    local plan = net.ReadUInt(7)
    local r = RL.RacerOf[ply]
    if not r or r.finished or r.dnf then return end

    if r.svc then
        Notify(ply, Msg("Pit stop em andamento: aguarde terminar."), 3)
    else
        r.plan = plan
    end
    RL.SendPitState(r)
end)

-- Chat:  !pit  abre/fecha o menu de pit (o mesmo da tecla M). O comando não aparece no chat.
hook.Add("PlayerSay", "RL_PitChat", function(ply, text)
    local t = string.lower(string.Trim(text))
    if t == "!pit" or t == "/pit" then
        net.Start("RL_PitOpen")
        net.Send(ply)
        return ""
    end
end)

-- ------------------------------------------------------------------ laço principal
local nextRefresh, nextErr = 0, 0

timer.Create("RL_PitTick", TICK, 0, function()
    local now = CurTime()
    if now >= nextRefresh then
        nextRefresh = now + 1
        RL.PitRefresh()
    end

    for _, r in ipairs(RL.Racers) do
        local ok, err = pcall(PitStep, r, now)
        if not ok and now >= nextErr then            -- um erro não derruba os outros pilotos; avisa no máximo a cada 5 s
            nextErr = now + 5
            ErrorNoHalt("[Race League] pit error: " .. tostring(err) .. "\n")
        end
    end
end)

hook.Add("InitPostEntity", "RL_PitRefresh", function()
    timer.Simple(1, RL.PitRefresh)
end)
