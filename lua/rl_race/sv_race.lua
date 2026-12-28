-- =====================================================================
--  sv_race.lua  -  lógica da corrida (somente servidor)
-- =====================================================================
local S, A, M = RL.State, RL.Action, RL.ModeType
local Msg, SessM = RL.M, RL.SessM         -- mensagens traduzíveis (veja sh_lang.lua): o cliente traduz para o idioma do jogador

util.AddNetworkString("RL_Sync")       -- servidor -> clientes: estado completo da corrida
util.AddNetworkString("RL_Action")     -- cliente  -> servidor: ações da interface
util.AddNetworkString("RL_Notify")     -- servidor -> piloto  : avisos na tela
util.AddNetworkString("RL_Invite")     -- servidor -> jogador : convite para a corrida
util.AddNetworkString("RL_OpenMenu")   -- servidor -> jogador : abre o menu (!corrida)
util.AddNetworkString("RL_Say")        -- servidor -> jogador(es): mensagem no chat (traduzida no cliente)

local cvCountdown = CreateConVar("rl_countdown", "5", FCVAR_ARCHIVE,
    "Segundos de contagem regressiva antes da largada.", 3, 15)
local INVITE_SECONDS = 90

-- Logo padrão do placar estilo Stock Car: se o addon tiver materials/race_league/logo.png,
-- os clientes baixam o arquivo ao entrar (em servidor dedicado).
if file.Exists("materials/race_league/logo.png", "GAME") then
    resource.AddFile("materials/race_league/logo.png")
end

-- ------------------------------------------------------------------ estado
RL.Phase        = RL.Phase        or S.LOBBY
RL.Session      = RL.Session      or RL.Sess.RACE   -- treino / classificação / corrida
RL.RaceMode     = RL.RaceMode     or M.LAPS         -- voltas ou tempo (só vale na corrida)
RL.Laps         = RL.Laps         or 3
RL.Duration     = RL.Duration     or 600       -- segundos (modo por tempo)
RL.CutAtTime    = RL.CutAtTime    or false     -- true: encerra seco no fim do tempo
RL.InviteOnly   = RL.InviteOnly   or false
RL.Invited      = RL.Invited      or {}        -- [Player] = expira em (CurTime)
RL.Racers       = RL.Racers       or {}        -- lista ordenada: índice = posição
RL.RacerOf      = RL.RacerOf      or {}        -- [Player] = piloto
RL.Gates        = RL.Gates        or {}        -- [1..N] = entidades (cache da corrida atual)
RL.NumCP        = RL.NumCP        or 0
RL.CountdownEnd = RL.CountdownEnd or 0
RL.RaceStart    = RL.RaceStart    or 0
RL.RaceElapsed  = RL.RaceElapsed  or 0
RL.Flag         = RL.Flag         or false     -- modo tempo: tempo esgotou, "última volta" (sem limite de tempo para cruzar a linha)
RL.NextId       = RL.NextId       or 0
RL.Record       = RL.Record       or nil
RL.NeedsRefresh = false
RL.Yellow       = RL.Yellow       or false     -- bandeira amarela ativa?
RL.YellowReason = RL.YellowReason or ""        -- motivo mostrado no banner (opcional)
RL.YellowSince  = RL.YellowSince  or 0         -- CurTime() em que foi acionada

-- Treino e classificação são sempre por TEMPO (bandeirada quando o tempo acaba). O modo escolhido para a
-- corrida (RL.RaceMode) fica guardado e volta a valer quando o admin escolhe "Corrida" de novo.
local function EffMode()
    if RL.IsBestLapSession(RL.Session) then return M.TIME end
    return RL.RaceMode
end
RL.EffectiveMode = EffMode

-- Treino e classificação: o placar é ordenado pela melhor volta de cada piloto.
local function BestLapSession() return RL.IsBestLapSession(RL.Session) end

-- Se o piloto "andar" mais que isso em 1 tick, foi teleporte/respawn: ignora o salto.
local TELEPORT_DIST2 = 4000 * 4000
-- Volta mais curta que isso (s) não conta como recorde.
local MIN_RECORD_LAP = 5

local function Notify(ply, msg, kind)
    if not IsValid(ply) then return end
    net.Start("RL_Notify")
    RL.WriteMsg(msg)              -- RL.M(...) ou texto comum (nomes, motivos digitados pelo admin)
    net.WriteUInt(kind or 1, 3)   -- 1 info, 2 bom, 3 erro, 4 destaque/recorde
    net.Send(ply)
end

-- Mensagem no chat: para todos (padrão) ou só para `to`. Cada jogador lê no idioma dele (o cliente monta o texto).
local function Say(msg, to)
    net.Start("RL_Say")
    RL.WriteMsg(msg)
    if IsValid(to) then net.Send(to) else net.Broadcast() end
    if not IsValid(to) and MsgN then MsgN("[Race League] " .. RL.Text(msg, RL.DefaultLang)) end    -- registro no console do servidor
end

RL.Notify, RL.Say = Notify, Say

-- ------------------------------------------------------------------ pista
-- Confere se existem checkpoints 1..N (2 <= N <= 4), sem repetição.
-- Retorna: ok, mensagem, tabela[índice]=entidade, quantidade
function RL.ValidateTrack()
    local found, count, dup = {}, 0, false
    for _, e in ipairs(ents.FindByClass("rl_checkpoint")) do
        local i = e:GetIndex()
        if i >= 1 and i <= RL.MaxCP then
            if found[i] then dup = true else found[i] = e; count = count + 1 end
        end
    end

    if dup then
        return false, Msg("Pista inválida: checkpoint duplicado."), found, count
    end
    if count < RL.MinCP then
        return false, Msg("Pista incompleta: crie ao menos 2 checkpoints."), found, count
    end
    for i = 1, count do
        if not found[i] then
            return false, Msg("Pista incompleta: falta o CP%d.", i), found, count
        end
    end
    return true, "", found, count
end

-- Cruzou o plano do portal entre p0 e p1?
-- Retorna  direção (1 = sentido certo, -1 = contramão)  e  fração (0..1) do trajeto em que cruzou.
function RL.GateCrossing(gate, p0, p1)
    local pos = gate:GetPos()
    local fwd = gate:GetForward()

    local d0 = (p0 - pos):Dot(fwd)
    local d1 = (p1 - pos):Dot(fwd)

    local dir
    if d0 < 0 and d1 >= 0 then
        dir = 1
    elseif d0 >= 0 and d1 < 0 then
        dir = -1
    else
        return nil
    end

    local frac = d0 / (d0 - d1)
    local hit  = p0 + (p1 - p0) * frac
    local rel  = hit - pos

    if math.abs(rel:Dot(gate:GetRight())) > gate:GetGateWidth()  * 0.5 then return nil end
    if math.abs(rel:Dot(gate:GetUp()))    > gate:GetGateHeight() * 0.5 then return nil end

    return dir, frac
end

-- ------------------------------------------------------------------ recorde da pista
local function RecordPath() return "race_league/record_" .. game.GetMap() .. ".json" end

function RL.LoadRecord()
    RL.Record = nil
    local raw = file.Read(RecordPath(), "DATA")
    if not raw then return end
    local t = util.JSONToTable(raw)
    if istable(t) and tonumber(t.time) then
        RL.Record = { time = tonumber(t.time), name = tostring(t.name or "?") }
    end
end

local function SaveRecord()
    file.CreateDir("race_league")
    file.Write(RecordPath(), util.TableToJSON(RL.Record))
end

-- true se bateu o recorde
local function CheckRecord(r, lapTime)
    if lapTime < MIN_RECORD_LAP then return false end
    if RL.Record and lapTime >= RL.Record.time then return false end

    RL.Record = { time = lapTime, name = r.name }
    SaveRecord()
    Notify(r.ply, Msg("NOVO RECORDE DA PISTA!  %s", RL.FormatTime(lapTime)), 4)
    Say(Msg("%s bateu o recorde da pista: %s", r.name, RL.FormatTime(lapTime)))
    return true
end

-- ------------------------------------------------------------------ classificação
-- Tempo final efetivo = tempo de chegada + punições de tempo.
local function EffTime(r)
    return r.finishTime + (r.penTime or 0)
end

-- Corrida: a posição vem da ORDEM DE PASSAGEM pelos checkpoints, não da distância em tempo real.
--   1) desqualificados no fim; quem abandonou logo antes;
--   2) mais checkpoints válidos primeiro;
--   3) mesmo número de checkpoints e os dois já terminaram: o menor tempo final (já com as punições de tempo);
--   4) senão, quem passou ANTES pelo último checkpoint que os dois já cruzaram (horário exato do cruzamento).
--      O placar só muda quando alguém cruza um checkpoint: andar mais perto do próximo não ultrapassa ninguém.
--      (Por tempo: quem cruzou a linha antes do fim do tempo ainda corre a última volta e fica à frente de quem
--      acabou de terminar com o mesmo número de checkpoints, porque passou antes.)
--   5) ainda sem nenhum checkpoint: vale a grade de largada, congelada na largada (BeginRace: r.gridDist);
--   6) empate exato: ordem de inscrição.
-- As punições de POSIÇÃO não entram aqui: são aplicadas depois do sort, em ApplyPositionPenalties.
local function RaceLess(a, b)
    local da, db = a.dsq and 1 or 0, b.dsq and 1 or 0
    if da ~= db then return da < db end
    if a.dnf ~= b.dnf then return b.dnf end
    if a.checks ~= b.checks then return a.checks > b.checks end
    if a.finished and b.finished then
        local ta, tb = EffTime(a), EffTime(b)
        if ta ~= tb then return ta < tb end
    elseif a.checks > 0 then
        local ta, tb = a.cross[a.checks] or math.huge, b.cross[b.checks] or math.huge
        if ta ~= tb then return ta < tb end
    else
        local ga, gb = a.gridDist or 0, b.gridDist or 0
        if ga ~= gb then return ga < gb end
    end
    return a.id < b.id
end

-- Treino e classificação (como na vida real): vale a MELHOR VOLTA, não a ordem de passagem dos checkpoints.
--   1) desqualificados no fim;
--   2) quem já marcou tempo vem antes de quem ainda não marcou;
--   3) menor melhor volta primeiro; empate exato: quem fez o tempo primeiro;
--   4) sem tempo: ordem de inscrição (estável, não balança enquanto os carros andam).
-- Quem abandonou ou saiu NÃO perde a posição: o tempo que já marcou continua valendo.
local function BestLapLess(a, b)
    if a.dsq ~= b.dsq then return b.dsq and true or false end

    local ha, hb = a.bestLap > 0, b.bestLap > 0
    if ha ~= hb then return ha end
    if ha then
        if a.bestLap ~= b.bestLap then return a.bestLap < b.bestLap end
        local ta, tb = a.bestAt or 0, b.bestAt or 0
        if ta ~= tb then return ta < tb end
    end
    return a.id < b.id
end

local function RacerLess(a, b)
    if BestLapSession() then return BestLapLess(a, b) end
    return RaceLess(a, b)
end

-- Punições de posição: cada piloto punido desce N lugares, sem passar de quem ainda está na corrida
-- (abandonos e desqualificados já estão no fim). Recebe uma lista JÁ ordenada por RacerLess.
-- Percorre de trás para frente: assim os índices ainda não processados continuam válidos.
local function ApplyPositionPenalties(list)
    local last = 0
    local byLap = BestLapSession()
    for i, r in ipairs(list) do
        -- corrida: não passa de quem ainda está correndo. Treino/classificação: quem saiu mantém o tempo
        -- marcado, então só os desqualificados ficam de fora.
        if byLap then
            if not r.dsq then last = i end
        elseif not r.dnf then
            last = i
        end
    end
    for i = last, 1, -1 do
        local r = list[i]
        local drop = r.penPos or 0
        if drop > 0 then
            local to = math.min(i + drop, last)
            if to > i then
                table.remove(list, i)
                table.insert(list, to, r)
            end
        end
    end
end

function RL.UpdateStandings()
    -- A ordem só depende de eventos (cruzamentos, término, abandono, punições) e não da posição dos carros:
    -- por isso depois do fim a classificação fica congelada e uma punição aplicada no resultado final não
    -- reordena quem ainda está dirigindo por aí.
    table.sort(RL.Racers, RacerLess)
    ApplyPositionPenalties(RL.Racers)

    -- treino / classificação: a diferença é para a MELHOR volta da sessão (-1 = ainda sem tempo)
    if BestLapSession() then
        local fastest
        for _, r in ipairs(RL.Racers) do
            if not r.dsq and r.bestLap > 0 and (not fastest or r.bestLap < fastest) then fastest = r.bestLap end
        end
        for _, r in ipairs(RL.Racers) do
            r.gap = (fastest and not r.dsq and r.bestLap > 0) and (r.bestLap - fastest) or -1
        end
        return
    end

    -- intervalo para o piloto da frente, medido no último checkpoint em comum
    for i, r in ipairs(RL.Racers) do
        r.gap = -1
        local ahead = RL.Racers[i - 1]
        if ahead and not r.finished and not r.dnf and r.checks > 0 then
            local ta, tr = ahead.cross[r.checks], r.cross[r.checks]
            if ta and tr then r.gap = math.max(tr - ta, 0) end
        end
    end
end

function RL.ResultText(r)
    if r.dsq then return Msg("DESQUALIFICADO") end

    local n = math.max(RL.NumCP, 1)
    local pen = ""
    if (r.penTime or 0) > 0 then pen = pen .. string.format("  (+%ds)", math.floor(r.penTime)) end
    if (r.penPos  or 0) > 0 then pen = pen .. string.format("  (-%d pos)", math.floor(r.penPos)) end
    if #(r.dtDue or {}) > 0 then pen = pen .. "  (DT)" end

    if BestLapSession() then
        -- treino / classificação: o que vale é a melhor volta
        local laps = math.floor(r.checks / n)
        local best = (r.bestLap > 0) and RL.FormatTime(r.bestLap) or Msg("sem tempo")
        local lp   = (laps == 1) and Msg("1 volta") or Msg("%d voltas", laps)
        return RL.MCat(best, "  (", lp, ")", ((r.penPos or 0) > 0 and string.format("  (-%d pos)", math.floor(r.penPos)) or ""))
    end

    if RL.RaceMode == M.TIME then
        local parts = { Msg("%d volta(s)", math.floor(r.checks / n)) }
        if r.finished then parts[#parts + 1] = "  -  " .. RL.FormatTime(EffTime(r)) end
        if r.dnf then parts[#parts + 1] = Msg("  (abandonou)") end
        parts[#parts + 1] = pen
        return RL.MCat(unpack(parts))
    end
    if r.finished then return RL.FormatTime(EffTime(r)) .. pen end
    if r.dnf then return RL.MCat(Msg("abandonou"), pen) end
    return RL.MCat(Msg("volta %d/%d", math.min(RL.LapOf(r.checks, n), RL.Laps), RL.Laps), pen)
end

-- ------------------------------------------------------------------ sincronização com os clientes
local function InvitedList()
    local list = {}
    for ply in pairs(RL.Invited) do
        if IsValid(ply) and RL.Invited[ply] and RL.Invited[ply] >= CurTime() and not RL.RacerOf[ply] then
            list[#list + 1] = ply:UserID()
        else
            RL.Invited[ply] = nil
        end
    end
    return list
end

local function WriteSync()
    local now = CurTime()
    local trackErr, ncp, found = "", RL.NumCP, RL.Gates       -- trackErr: "" ou mensagem

    if RL.Phase == S.LOBBY or RL.Phase == S.FINISHED then
        local ok, err, f, n = RL.ValidateTrack()
        found = f
        if RL.Phase == S.LOBBY then trackErr, ncp = (ok and "" or err), n end
    end

    local mask = 0
    for i = 1, RL.MaxCP do
        if IsValid(found[i]) then mask = mask + bit.lshift(1, i - 1) end
    end

    local elapsed, timeLeft = 0, 0
    if RL.Phase == S.RACING then
        elapsed = now - RL.RaceStart
        -- depois da bandeirada (última volta) fica em 0: não há prazo, a sessão só acaba quando todos terminam
        if EffMode() == M.TIME then
            timeLeft = math.max(RL.RaceStart + RL.Duration - now, 0)
        end
    elseif RL.Phase == S.FINISHED then
        elapsed = RL.RaceElapsed
    end

    net.WriteUInt(RL.Phase, 3)
    net.WriteUInt(RL.RaceMode, 2)       -- modo escolhido para a corrida (o cliente ignora fora da corrida)
    net.WriteUInt(RL.Session, 2)        -- treino / classificação / corrida
    net.WriteUInt(RL.Laps, 7)
    net.WriteUInt(RL.Duration, 14)
    net.WriteBool(RL.CutAtTime)
    net.WriteBool(RL.InviteOnly)
    net.WriteUInt(cvCountdown:GetInt(), 4)
    net.WriteUInt(ncp, 3)
    net.WriteUInt(mask, 4)
    net.WriteBool(RL.Flag)
    net.WriteFloat(RL.Phase == S.COUNTDOWN and math.max(RL.CountdownEnd - now, 0) or 0)
    net.WriteFloat(elapsed)
    net.WriteFloat(timeLeft)
    RL.WriteMsg(trackErr)

    if RL.Record then
        net.WriteBool(true)
        net.WriteFloat(RL.Record.time)
        net.WriteString(RL.Record.name)
    else
        net.WriteBool(false)
    end

    local invited = InvitedList()
    net.WriteUInt(#invited, 8)
    for _, uid in ipairs(invited) do net.WriteUInt(uid, 32) end

    net.WriteUInt(#RL.Racers, 6)
    for _, r in ipairs(RL.Racers) do
        local active = RL.Phase == S.RACING and not r.finished and not r.dnf
        net.WriteString(r.name)
        net.WriteUInt(r.uid, 32)
        net.WriteUInt(math.min(r.checks, 16383), 14)
        net.WriteUInt((r.finished and 1 or 0) + (r.dnf and 2 or 0) + (r.dsq and 4 or 0) + (r.inPit and 8 or 0), 4)
        net.WriteFloat(r.finished and EffTime(r) or 0)     -- tempo final JÁ com as punições de tempo
        net.WriteFloat(r.bestLap)
        net.WriteFloat(r.lastLap)
        net.WriteFloat(r.gap)
        net.WriteFloat(active and (now - r.lapStart) or 0)
        net.WriteFloat(r.penTime or 0)
        net.WriteUInt(math.min(r.penPos or 0, 31), 5)
        net.WriteUInt(math.min(#(r.dtDue or {}), 7), 3)       -- drive-throughs pendentes
    end

    -- bandeira amarela (sempre no fim do pacote)
    local yellow = RL.Yellow and RL.Phase == S.RACING
    net.WriteBool(yellow)
    if yellow then
        net.WriteString(RL.YellowReason)
        net.WriteFloat(now - RL.YellowSince)
    end
end

function RL.BroadcastSync()
    net.Start("RL_Sync")
    WriteSync()
    net.Broadcast()
end

function RL.SendSync(ply)
    if not IsValid(ply) then return end
    net.Start("RL_Sync")
    WriteSync()
    net.Send(ply)
end

-- 4x por segundo durante a corrida; 1x a cada 2 s no resto (mantém "pista inválida", convites etc. atualizados)
timer.Create("RL_SyncRace", 0.25, 0, function()
    if RL.Phase == S.RACING then
        RL.UpdateStandings()
        RL.BroadcastSync()
    elseif RL.Phase == S.COUNTDOWN then
        RL.BroadcastSync()
    end
end)

timer.Create("RL_SyncIdle", 2, 0, function()
    if RL.Phase == S.LOBBY or RL.Phase == S.FINISHED then RL.BroadcastSync() end
end)

-- ------------------------------------------------------------------ pilotos e convites
local function NewRacer(ply)
    RL.NextId = RL.NextId + 1
    return {
        id = RL.NextId, ply = ply, name = ply:Nick(), uid = ply:UserID(),
        checks = 0, finished = false, dnf = false, finishTime = 0,
        lastPos = nil, lastT = 0, lapStart = 0, lastLap = 0, bestLap = 0, bestAt = 0,
        cross = {}, gap = -1, gridDist = 0, nextWarn = 0,
        -- punições (desqualificado também tem dnf = true: fica fora de rastreamento e da corrida)
        dsq = false, dnfBeforeDsq = false, penTime = 0, penPos = 0, dtDue = {}, dtRun = false,
        -- pit e pneus (veja sv_pit.lua). O plano (o que fazer no próximo pit stop) vale desde a inscrição.
        key = RL.PlayerKey(ply), plan = 0, tire = { 1, 1, 1, 1 },
        inPit = false, pits = 0, pitTime = 0, svc = nil, car = nil,
    }
end

local function IsInvited(ply)
    local t = RL.Invited[ply]
    if not t then return false end
    if t < CurTime() then RL.Invited[ply] = nil return false end
    return true
end

function RL.Join(ply, force)
    if not IsValid(ply) or RL.RacerOf[ply] then return end
    if RL.Phase ~= S.LOBBY then
        Notify(ply, Msg("As inscrições estão fechadas."), 3)
        return
    end
    if RL.InviteOnly and not force and not ply:IsAdmin() and not IsInvited(ply) then
        Notify(ply, Msg("%s é somente por convite.", SessM(RL.Session, "this")), 3)
        return
    end
    if #RL.Racers >= RL.MaxRacers then
        Notify(ply, SessM(RL.Session, "full"), 3)
        return
    end

    local r = NewRacer(ply)
    RL.RacerOf[ply] = r
    RL.Invited[ply] = nil
    table.insert(RL.Racers, r)
    Notify(ply, Msg("Você entrou %s!", SessM(RL.Session, "at")), 2)
    RL.BroadcastSync()
end

function RL.Leave(ply, silent)
    local r = RL.RacerOf[ply]
    if not r then return end

    if RL.Phase == S.RACING then
        -- durante a corrida o piloto fica na tabela como "abandonou"
        if r.finished or r.dnf then return end
        r.dnf = true
        if BestLapSession() then
            if r.bestLap > 0 then
                Say(Msg("%s saiu %s.  O melhor tempo dele (%s) continua valendo.", r.name, SessM(RL.Session, "of"), RL.FormatTime(r.bestLap)))
            else
                Say(Msg("%s saiu %s.", r.name, SessM(RL.Session, "of")))
            end
        else
            Say(Msg("%s abandonou a corrida.", r.name))
        end
        RL.UpdateStandings()
        RL.CheckAllDone()
    elseif RL.Phase == S.FINISHED then
        return
    else
        RL.RacerOf[ply] = nil
        table.RemoveByValue(RL.Racers, r)
    end

    if not silent then Notify(ply, Msg("Você saiu %s.", SessM(RL.Session, "of")), 1) end
    RL.BroadcastSync()
end

-- admin tira alguém da corrida
function RL.Kick(admin, ply)
    if not RL.RacerOf[ply] then return end
    RL.Leave(ply, true)
    Notify(ply, Msg("Você foi removido %s por um admin.", SessM(RL.Session, "of")), 3)
end

function RL.Invite(admin, targets)
    if RL.Phase ~= S.LOBBY then
        Notify(admin, Msg("Só dá para convidar antes da largada."), 3)
        return
    end

    local sent = 0
    for _, ply in ipairs(targets) do
        if IsValid(ply) and ply ~= admin and not RL.RacerOf[ply] then
            RL.Invited[ply] = CurTime() + INVITE_SECONDS
            net.Start("RL_Invite")
            net.WriteString(admin:Nick())
            net.WriteFloat(INVITE_SECONDS)
            net.Send(ply)
            sent = sent + 1
        end
    end

    Notify(admin, Msg("%d convite(s) enviado(s).", sent), sent > 0 and 2 or 3)
    RL.BroadcastSync()
end

hook.Add("PlayerDisconnected", "RL_Disconnect", function(ply)
    RL.Invited[ply] = nil
    RL.Leave(ply, true)
end)

-- ------------------------------------------------------------------ configuração (feita pelo admin na interface)
function RL.SetLaps(n)
    RL.Laps = math.Clamp(math.floor(n), 1, RL.MaxLaps)
    RL.BroadcastSync()
end

-- session (opcional): RL.Sess.PRACTICE / QUALI / RACE. Sem ele, o tipo de sessão continua o mesmo.
function RL.Configure(admin, mode, laps, minutes, cut, inviteOnly, countdown, session)
    if RL.Phase ~= S.LOBBY then
        Notify(admin, Msg("Só dá para configurar antes da largada."), 3)
        return
    end
    if session == RL.Sess.PRACTICE or session == RL.Sess.QUALI or session == RL.Sess.RACE then
        RL.Session = session
    end
    RL.RaceMode  = (mode == M.TIME) and M.TIME or M.LAPS
    RL.Laps      = math.Clamp(math.floor(laps), 1, RL.MaxLaps)
    RL.Duration  = math.Clamp(math.floor(minutes), 1, RL.MaxMinutes) * 60
    RL.CutAtTime = cut and true or false
    RL.InviteOnly = inviteOnly and true or false
    cvCountdown:SetInt(math.Clamp(math.floor(countdown), 3, 15))
    RL.BroadcastSync()
end

-- ------------------------------------------------------------------ fluxo da corrida
function RL.Reset()
    if RL.PitClearAll then RL.PitClearAll() end      -- solta os carros (limitador, trava do pit, aderência dos pneus)
    RL.Phase        = S.LOBBY
    RL.Racers       = {}
    RL.RacerOf      = {}
    RL.Invited      = {}
    RL.RaceElapsed  = 0
    RL.Flag         = false
    RL.Yellow       = false
    RL.NeedsRefresh = false
    RL.BroadcastSync()
end

function RL.Start(admin)
    if RL.Phase ~= S.LOBBY then return end

    local ok, err, gates, n = RL.ValidateTrack()
    if not ok then Notify(admin, err, 3) return end
    if #RL.Racers < 1 then Notify(admin, Msg("Nenhum piloto inscrito."), 3) return end

    RL.Gates, RL.NumCP = gates, n
    RL.Phase = S.COUNTDOWN
    RL.Invited = {}
    RL.CountdownEnd = CurTime() + cvCountdown:GetInt()
    for _, r in ipairs(RL.Racers) do r.lastPos = nil end

    if BestLapSession() then
        Say(Msg("%s: %d minuto(s), %d piloto(s). Vale a MELHOR VOLTA. Largada em %d segundos!",
            SessM(RL.Session, "caps"), math.floor(RL.Duration / 60), #RL.Racers, cvCountdown:GetInt()))
    elseif RL.RaceMode == M.TIME then
        Say(Msg("Corrida por TEMPO: %d minuto(s), %d piloto(s). Largada em %d segundos!",
            math.floor(RL.Duration / 60), #RL.Racers, cvCountdown:GetInt()))
    else
        Say(Msg("Corrida de %d volta(s), %d piloto(s). Largada em %d segundos!",
            RL.Laps, #RL.Racers, cvCountdown:GetInt()))
    end
    RL.BroadcastSync()
end

local function BeginRace()
    local now = CurTime()
    RL.Phase     = S.RACING
    RL.RaceStart = now
    RL.Flag      = false
    RL.Yellow    = false

    -- grade de largada: a distância até o 1º checkpoint a cruzar, medida UMA vez, no sinal verde. Ela só
    -- decide a ordem até alguém cruzar o primeiro checkpoint; depois vale a ordem de passagem.
    local firstGate = RL.NumCP > 0 and RL.Gates[RL.NextIndex(0, RL.NumCP)] or nil
    for _, r in ipairs(RL.Racers) do
        r.checks, r.cross, r.lastPos, r.lastT = 0, {}, nil, now
        r.lapStart, r.lastLap, r.bestLap, r.bestAt = now, 0, 0, 0
        r.finished, r.dnf, r.finishTime, r.gap = false, false, 0, -1
        r.dsq, r.dnfBeforeDsq, r.penTime, r.penPos = false, false, 0, 0
        r.gridDist = 1e9
        if IsValid(firstGate) and IsValid(r.ply) then r.gridDist = r.ply:WorldSpaceCenter():Distance(firstGate:GetPos()) end
    end

    if RL.PitBegin then RL.PitBegin() end            -- pneus novos, contadores de pit zerados

    if RL.Session == RL.Sess.PRACTICE then Say(Msg("LARGADA! Bom treino!"))
    elseif RL.Session == RL.Sess.QUALI then Say(Msg("LARGADA! Boa classificação!"))
    else Say(Msg("LARGADA! Boa corrida!")) end
    RL.UpdateStandings()
    RL.BroadcastSync()
end

function RL.EndRace()
    if RL.Phase ~= S.RACING then return end

    RL.UpdateStandings()
    RL.RaceElapsed = CurTime() - RL.RaceStart
    RL.Phase = S.FINISHED
    RL.Yellow = false          -- corrida encerrada: a bandeira amarela sai
    if RL.PitClearAll then RL.PitClearAll() end

    if RL.Session == RL.Sess.PRACTICE then
        Say(Msg("Treino encerrado! Melhores voltas:"))
    elseif RL.Session == RL.Sess.QUALI then
        Say(Msg("Classificação encerrada! Grid de largada:"))
    else
        Say(Msg("Corrida encerrada! Resultado final:"))
    end
    for i, r in ipairs(RL.Racers) do
        Say(Msg("%dº  %s  -  %s", i, r.name, RL.ResultText(r)))
    end
    local pole = RL.Racers[1]
    if RL.Session == RL.Sess.QUALI and pole and not pole.dsq and pole.bestLap > 0 then
        Say(Msg("POLE POSITION: %s  -  %s", pole.name, RL.FormatTime(pole.bestLap)))
    end
    RL.BroadcastSync()
end

function RL.CheckAllDone()
    if RL.Phase ~= S.RACING then return end
    for _, r in ipairs(RL.Racers) do
        if not r.finished and not r.dnf then return end
    end
    RL.EndRace()
end

-- Posição atual de um piloto (já com as punições), SEM mexer em RL.Racers:
-- é chamada de dentro do loop do Think, que está percorrendo essa mesma lista.
local function PlaceOf(r)
    local list = {}
    for _, o in ipairs(RL.Racers) do list[#list + 1] = o end
    table.sort(list, RacerLess)
    ApplyPositionPenalties(list)
    return table.KeyFromValue(list, r) or #list
end

local function FinishRacer(r, tc)
    r.finished   = true
    r.finishTime = tc - RL.RaceStart          -- tempo bruto; as punições de tempo entram em EffTime()

    local place = PlaceOf(r)

    if BestLapSession() then
        -- a posição pode mudar até o último piloto receber a bandeirada
        Say(Msg("%s recebeu a bandeirada: %dº tempo - %s", r.name, place, RL.ResultText(r)))
        Notify(r.ply, Msg("BANDEIRADA! %dº tempo  -  %s", place, RL.FormatTime(r.bestLap)), 4)
        return
    end

    Say(Msg("%s terminou em %dº lugar - %s", r.name, place, RL.ResultText(r)))
    Notify(r.ply, Msg("BANDEIRADA! %dº lugar  -  %s", place, RL.FormatTime(EffTime(r))), 4)
end

-- ------------------------------------------------------------------ detecção
local function Warn(r, now, msg)
    if now < r.nextWarn then return end
    r.nextWarn = now + 2.5
    Notify(r.ply, msg, 3)
end

local function OnCross(r, idx, dir, tc, now)
    local n        = RL.NumCP
    local expected = RL.NextIndex(r.checks, n)

    if dir < 0 then
        -- contramão: cruzou ao contrário o checkpoint que esperava ou o que acabou de passar
        local lastPassed = r.checks > 0 and RL.NextIndex(r.checks - 1, n) or nil
        if idx == expected or idx == lastPassed then
            Warn(r, now, Msg("CONTRAMÃO! Dê meia-volta."))
        end
        return
    end

    if idx == expected then
        r.checks = r.checks + 1
        r.cross[r.checks] = tc          -- horário exato (interpolado) do cruzamento
        RL.NeedsRefresh = true

        if r.checks % n == 0 then       -- fechou a volta (cruzou o CP1)
            local lapNo   = math.floor(r.checks / n)
            local lapTime = tc - r.lapStart
            local oldBest = r.bestLap
            r.lastLap, r.lapStart = lapTime, tc
            local improved = (r.bestLap <= 0 or lapTime < r.bestLap)
            if improved then r.bestLap, r.bestAt = lapTime, tc end

            local isRecord = CheckRecord(r, lapTime)

            local done
            if EffMode() == M.LAPS then
                done = r.checks >= RL.Laps * n
            else
                done = RL.Flag          -- por tempo: terminou quem cruza a linha depois do tempo esgotar
            end

            if RL.DtLapDone then RL.DtLapDone(r, lapNo, done) end      -- drive-through vencido vira tempo (sv_pit.lua)

            if done then
                FinishRacer(r, tc)
            elseif not isRecord then
                if BestLapSession() then
                    -- treino / classificação: mostra a volta e onde ela deixa o piloto no placar
                    if improved then
                        Notify(r.ply, Msg("Volta %d  -  %s  -  SUA MELHOR!  (%dº)", lapNo, RL.FormatTime(lapTime), PlaceOf(r)), 2)
                    else
                        Notify(r.ply, Msg("Volta %d  -  %s  (melhor: %s)", lapNo, RL.FormatTime(lapTime), RL.FormatTime(oldBest)), 1)
                    end
                elseif EffMode() == M.LAPS then
                    Notify(r.ply, Msg("Volta %d/%d concluída  -  %s", lapNo, RL.Laps, RL.FormatTime(lapTime)), 2)
                else
                    Notify(r.ply, Msg("Volta %d concluída  -  %s", lapNo, RL.FormatTime(lapTime)), 2)
                end
            end
        else
            Notify(r.ply, "CP" .. idx .. "  -  " .. RL.FormatTime(tc - r.lapStart), 1)      -- (sem palavras: igual em todos os idiomas)
        end

    elseif (idx == 1 and expected >= 3) or (idx >= 2 and idx > expected) then
        -- passou direto por um checkpoint (atalho)
        Warn(r, now, Msg("Checkpoint perdido! Volte e passe pelo CP%d.", expected))
    end
end

local function TrackRacer(r, now)
    local ply = r.ply
    if not IsValid(ply) or not ply:Alive() then r.lastPos = nil return end

    local pos, prev, prevT = ply:WorldSpaceCenter(), r.lastPos, r.lastT
    r.lastPos, r.lastT = pos, now
    if not prev then return end
    if pos:DistToSqr(prev) > TELEPORT_DIST2 then return end

    for idx = 1, RL.NumCP do
        local gate = RL.Gates[idx]
        if IsValid(gate) then
            local dir, frac = RL.GateCrossing(gate, prev, pos)
            if dir then
                OnCross(r, idx, dir, prevT + (now - prevT) * frac, now)
                if r.finished then break end
            end
        end
    end

    -- entrada / saída do pitlane (sv_pit.lua)
    if not r.finished and RL.PitTrack then RL.PitTrack(r, prev, pos) end
end

hook.Add("Think", "RL_Tick", function()
    if RL.Phase == S.COUNTDOWN then
        if CurTime() >= RL.CountdownEnd then BeginRace() end
        return
    end
    if RL.Phase ~= S.RACING then return end

    local now = CurTime()

    -- corrida por tempo (treino e classificação são sempre por tempo): quando o cronômetro zera começa a
    -- ÚLTIMA VOLTA e não há prazo para terminá-la. A sessão só acaba quando todos os pilotos terminam ou saem
    -- (CheckAllDone), ou quando o admin encerra. Só a opção "encerrar seco" (CutAtTime) para na hora.
    if EffMode() == M.TIME and not RL.Flag and now >= RL.RaceStart + RL.Duration then
        if RL.CutAtTime then
            Say(Msg("TEMPO ESGOTADO!"))
            RL.EndRace()
            return
        end
        RL.Flag = true
        Say(Msg("TEMPO ESGOTADO! Última volta: cada piloto termina ao cruzar a linha de chegada."))
        RL.BroadcastSync()
    end

    for _, r in ipairs(RL.Racers) do
        if not r.finished and not r.dnf then TrackRacer(r, now) end
    end

    if RL.NeedsRefresh then
        RL.NeedsRefresh = false
        RL.UpdateStandings()
        RL.CheckAllDone()
        if RL.Phase == S.RACING then RL.BroadcastSync() end
    end
end)

-- ------------------------------------------------------------------ persistência da pista (por mapa)
local function LayoutPath() return "race_league/layout_" .. game.GetMap() .. ".json" end

function RL.SaveLayout()
    local data = { cps = {} }

    for _, e in ipairs(ents.FindByClass("rl_checkpoint")) do
        local p, a = e:GetPos(), e:GetAngles()
        data.cps[#data.cps + 1] = {
            i = e:GetIndex(), x = p.x, y = p.y, z = p.z,
            pit = a.p, yaw = a.y, rol = a.r,
            w = e:GetGateWidth(), h = e:GetGateHeight(),
        }
    end

    data.pit = RL.PitSaveData and RL.PitSaveData() or {}     -- zonas de pit (sv_pit.lua)

    file.CreateDir("race_league")
    file.Write(LayoutPath(), util.TableToJSON(data, true))
end

-- agrupa várias alterações seguidas e espera a remoção das entidades antigas
local function SaveLayoutSoon()
    timer.Create("RL_SaveLayout", 0.3, 1, RL.SaveLayout)
end
RL.SaveLayoutSoon = SaveLayoutSoon

function RL.SpawnCheckpoint(idx, pos, ang, w, h)
    local e
    for _, old in ipairs(ents.FindByClass("rl_checkpoint")) do
        if old:GetIndex() == idx then e = old break end
    end
    if not IsValid(e) then
        e = ents.Create("rl_checkpoint")
        if not IsValid(e) then return end
        e:Spawn()
    end
    e:SetPos(pos)
    e:SetAngles(ang)
    e:SetIndex(idx)
    e:SetGateWidth(w or 700)
    e:SetGateHeight(h or 400)
    return e
end

function RL.LoadLayout()
    local raw = file.Read(LayoutPath(), "DATA")
    if not raw then return end
    local data = util.JSONToTable(raw)
    if not istable(data) then return end

    for _, c in ipairs(data.cps or {}) do
        RL.SpawnCheckpoint(c.i, Vector(c.x, c.y, c.z), Angle(c.pit, c.yaw, c.rol), c.w, c.h)
    end

    if RL.PitLoadData then RL.PitLoadData(data.pit) end      -- zonas de pit (sv_pit.lua)
end

hook.Add("InitPostEntity", "RL_LoadAll", function()
    RL.LoadLayout()
    RL.LoadRecord()
end)

hook.Add("PostCleanupMap", "RL_ReloadAfterCleanup", function()
    RL.Gates = {}
    RL.LoadLayout()
end)

RL.LoadRecord()

-- Cria/move o checkpoint para onde o admin está, apontando para onde ele olha.
function RL.PlaceCheckpoint(ply, idx, w, h)
    if RL.Phase == S.COUNTDOWN or RL.Phase == S.RACING then
        Notify(ply, Msg("Não dá para editar a pista durante a corrida."), 3)
        return false
    end

    idx = math.floor(tonumber(idx) or 0)
    if idx < 1 or idx > RL.MaxCP then return false end

    local old
    for _, e in ipairs(ents.FindByClass("rl_checkpoint")) do
        if e:GetIndex() == idx then old = e break end
    end
    w = math.Clamp(tonumber(w) or (old and old:GetGateWidth())  or 700, 200, 4000)
    h = math.Clamp(tonumber(h) or (old and old:GetGateHeight()) or 400, 100, 2000)

    local pos = ply:GetPos() + Vector(0, 0, h * 0.5)         -- base do portal no chão
    local ang = Angle(0, ply:EyeAngles().y, 0)               -- Forward = sentido da corrida
    RL.SpawnCheckpoint(idx, pos, ang, w, h)
    SaveLayoutSoon()

    Notify(ply, Msg("CP%d posicionado (%d x %d).", idx, w, h), 2)
    RL.BroadcastSync()
    return true
end

function RL.RemoveCheckpoint(ply, idx)
    if RL.Phase == S.COUNTDOWN or RL.Phase == S.RACING then
        Notify(ply, Msg("Não dá para editar a pista durante a corrida."), 3)
        return
    end
    for _, e in ipairs(ents.FindByClass("rl_checkpoint")) do
        if e:GetIndex() == idx then e:Remove() end
    end
    SaveLayoutSoon()
    Notify(ply, Msg("CP%d removido.", idx), 1)
    timer.Simple(0.2, RL.BroadcastSync)
end

-- máscara de bits dos checkpoints existentes (bit i-1 = CPi)
function RL.CurrentMask()
    local _, _, found = RL.ValidateTrack()
    local mask = 0
    for i = 1, RL.MaxCP do
        if IsValid(found[i]) then mask = mask + bit.lshift(1, i - 1) end
    end
    return mask
end

local function TrackLocked(ply)
    if RL.Phase == S.COUNTDOWN or RL.Phase == S.RACING then
        Notify(ply, Msg("Não dá para editar a pista durante a corrida."), 3)
        return true
    end
    return false
end
RL.TrackLocked = TrackLocked

-- Chamado pela ferramenta no 2º clique: cria o checkpoint no próximo número livre (CP1, CP2, ...).
function RL.CreateCheckpointFromPoints(ply, a, b)
    if TrackLocked(ply) then return false end

    local idx = RL.FirstFree(RL.CurrentMask())
    if not idx then
        Notify(ply, Msg("Já existem %d checkpoints. Apague um no menu (!corrida > Pista).", RL.MaxCP), 3)
        return false
    end

    local g, err = RL.GateFromPoints(a, b, ply:EyePos(), ply:GetAimVector(), RL.cvGateHeight:GetInt())
    if not g then
        Notify(ply, err, 3)
        return false
    end

    RL.SpawnCheckpoint(idx, g.center, Angle(0, g.yaw, 0), g.width, g.height)
    SaveLayoutSoon()
    if idx == 1 then
        Notify(ply, Msg("CP%d criado  (%d x %d)  -  largada / chegada", idx, g.width, g.height), 2)
    else
        Notify(ply, Msg("CP%d criado  (%d x %d)", idx, g.width, g.height), 2)
    end
    RL.BroadcastSync()
    return true
end

-- vira o checkpoint 180 graus (caso a ferramenta tenha escolhido o sentido errado)
function RL.FlipCheckpoint(ply, idx)
    if TrackLocked(ply) then return end
    for _, e in ipairs(ents.FindByClass("rl_checkpoint")) do
        if e:GetIndex() == idx then
            e:SetAngles(Angle(0, e:GetAngles().y + 180, 0))
            SaveLayoutSoon()
            Notify(ply, Msg("CP%d: sentido invertido.", idx), 1)
            return
        end
    end
end

function RL.ClearCheckpoints(ply)
    if TrackLocked(ply) then return end
    for _, e in ipairs(ents.FindByClass("rl_checkpoint")) do e:Remove() end
    SaveLayoutSoon()
    Notify(ply, Msg("Todos os checkpoints foram apagados."), 1)
    timer.Simple(0.2, RL.BroadcastSync)
end

-- mode: 0 (padrão) = cria checkpoints; 1 = entrada do pitlane; 2 = saída do pitlane; 3 = fileira de pit (veja sv_pit.lua)
function RL.GiveTool(ply, mode)
    mode = mode or 0
    if not ply:HasWeapon("rl_checkpoint_tool") then ply:Give("rl_checkpoint_tool") end
    ply:SelectWeapon("rl_checkpoint_tool")

    local wep = ply:GetWeapon("rl_checkpoint_tool")
    if IsValid(wep) then
        wep:SetMode(mode)
        wep:SetHasA(false)
    end

    if mode == 0 then
        Notify(ply, Msg("Ferramenta de Checkpoint equipada: clique nas duas bordas da pista."), 2)
    elseif mode == 3 then
        Notify(ply, Msg("Ferramenta equipada: clique no começo da fileira de pit e depois na direção dela."), 2)
    else
        Notify(ply, Msg("Ferramenta equipada: clique nas duas bordas do pitlane."), 2)
    end
end

function RL.ClearRecord()
    RL.Record = nil
    file.Delete(RecordPath())
    RL.BroadcastSync()
end

-- =====================================================================
--  BANDEIRA AMARELA E PUNIÇÕES  (direção de prova)
-- =====================================================================

-- Limpa um texto digitado pelo admin: sem caracteres de controle, UTF-8 válido, no máximo n caracteres.
local function CleanText(s, n)
    s = string.Trim(tostring(s or ""))
    s = (string.gsub(s, "%c", ""))
    local len = utf8.len(s)
    if not len then return "" end
    if len > n then s = string.sub(s, 1, utf8.offset(s, n + 1) - 1) end
    return s
end

local function WhyText(reason)
    return reason ~= "" and Msg("  Motivo: %s", reason) or ""
end

function RL.RacerByUid(uid)
    for _, r in ipairs(RL.Racers) do
        if r.uid == uid then return r end
    end
end

-- ------------------------------------------------------------------ bandeira amarela
-- on = true aciona (só durante a corrida); on = false aciona a bandeira verde (libera a pista).
function RL.SetYellow(admin, on, reason)
    if on then
        if RL.Phase ~= S.RACING then
            Notify(admin, Msg("A bandeira amarela só pode ser acionada durante a corrida."), 3)
            return false
        end
        if RL.Yellow then
            Notify(admin, Msg("A bandeira amarela já está ativa. Para liberar a pista: !verde"), 3)
            return false
        end
        RL.Yellow, RL.YellowSince = true, CurTime()
        RL.YellowReason = CleanText(reason, 48)
        Say(Msg("BANDEIRA AMARELA!  Proibido ultrapassar, reduzam a velocidade.%s", WhyText(RL.YellowReason)))
    else
        if not RL.Yellow then
            Notify(admin, Msg("Não há bandeira amarela ativa."), 3)
            return false
        end
        RL.Yellow, RL.YellowReason = false, ""
        Say(Msg("BANDEIRA VERDE!  Pista liberada, corrida normalizada."))
    end

    RL.BroadcastSync()
    return true
end

-- ------------------------------------------------------------------ punições
-- kind: RL.PenKind.TIME (+segundos no tempo final; o piloto pode cumpri-los no pit) | POS (perde posições) |
--       DSQ (desqualifica) | DT (drive-through: passar pelo pitlane sem parar)
function RL.Penalize(admin, r, kind, value, reason)
    if RL.Phase ~= S.RACING and RL.Phase ~= S.FINISHED then
        Notify(admin, Msg("Punições só podem ser aplicadas durante ou depois da corrida."), 3)
        return false
    end
    if not r then
        Notify(admin, Msg("Piloto não encontrado na corrida."), 3)
        return false
    end
    if r.dsq then
        Notify(admin, Msg("%s já está desqualificado.", r.name), 3)
        return false
    end

    local K = RL.PenKind
    if kind == K.TIME and BestLapSession() then
        -- o tempo da sessão é a melhor volta: somar segundos a um "tempo final" não faria sentido
        Notify(admin, Msg("Punição de tempo só vale na corrida. Use posição ou desqualificação %s.", SessM(RL.Session, "at")), 3)
        return false
    end
    if kind == K.DT then
        if BestLapSession() then
            Notify(admin, Msg("Drive-through só vale na corrida. Use posição ou desqualificação %s.", SessM(RL.Session, "at")), 3)
            return false
        end
        if RL.Phase ~= S.RACING or r.finished or r.dnf then
            Notify(admin, Msg("%s já não está em pista: use punição de tempo.", r.name), 3)
            return false
        end
        local info = RL.PitInfo or {}
        if not (IsValid(info.entry) and IsValid(info.exit)) then
            Notify(admin, Msg("Defina a entrada e a saída do pitlane (aba Pit): sem elas ninguém consegue cumprir um drive-through."), 4)
            return false
        end
    end
    local wasFinished = RL.Phase == S.FINISHED
    local why = WhyText(CleanText(reason, 60))
    local msg, toPilot

    if kind == K.TIME then
        local sec = math.Clamp(math.floor(value), 1, RL.MaxPenSeconds)
        r.penTime = math.min((r.penTime or 0) + sec, 3600)
        msg     = Msg("PUNIÇÃO: %s recebeu +%d segundo(s) no tempo final.%s", r.name, sec, why)
        toPilot = Msg("Punição: +%d segundo(s) no seu tempo final. Dá para cumpri-la no pit (menu M).", sec)
    elseif kind == K.POS then
        local n = math.Clamp(math.floor(value), 1, RL.MaxPenPositions)
        r.penPos = math.min((r.penPos or 0) + n, 31)
        msg     = Msg("PUNIÇÃO: %s perdeu %d posição(ões).%s", r.name, n, why)
        toPilot = Msg("Punição: você perde %d posição(ões).", n)
    elseif kind == K.DT then
        local ok, why2 = RL.DriveThroughAdd(r)
        if not ok then
            Notify(admin, Msg("%s %s", r.name, why2), 3)
            return false
        end
        local laps = RL.cvDtLaps:GetInt()
        local prazo = ""
        if laps == 1 then prazo = Msg(" (prazo: 1 volta)")
        elseif laps > 1 then prazo = Msg(" (prazo: %d voltas)", laps) end
        msg     = Msg("PUNIÇÃO: %s recebeu um DRIVE-THROUGH%s.%s", r.name, prazo, why)
        toPilot = Msg("DRIVE-THROUGH! Passe pelo pitlane sem parar%s. O pit stop fica bloqueado até cumprir.", prazo)
    elseif kind == K.DSQ then
        r.dnfBeforeDsq = r.dnf and true or false
        r.dsq, r.dnf = true, true          -- fora da corrida: deixa de ser rastreado
        msg     = Msg("DESQUALIFICADO: %s está fora %s.%s", r.name, SessM(RL.Session, "of"), why)
        toPilot = Msg("Você foi DESQUALIFICADO %s.", SessM(RL.Session, "of"))
    else
        return false
    end

    Say(msg)
    Notify(r.ply, toPilot, 3)

    RL.UpdateStandings()
    RL.CheckAllDone()                      -- (só age durante a corrida) se era o último piloto ativo, encerra
    if RL.SendPitState then RL.SendPitState(r) end         -- o menu de pit do piloto já mostra a punição

    -- resultado final já fechado: avisa onde o piloto ficou depois da punição
    if wasFinished and kind ~= K.DSQ then
        local place = table.KeyFromValue(RL.Racers, r)
        if place then Say(Msg("%s agora está em %dº na classificação final.", r.name, place)) end
    end

    RL.BroadcastSync()
    return true
end

-- Remove todas as punições do piloto (inclusive a desqualificação).
function RL.ClearPenalties(admin, r)
    if RL.Phase ~= S.RACING and RL.Phase ~= S.FINISHED then
        Notify(admin, Msg("Não há punições fora da corrida."), 3)
        return false
    end
    if not r then
        Notify(admin, Msg("Piloto não encontrado na corrida."), 3)
        return false
    end
    if (r.penTime or 0) == 0 and (r.penPos or 0) == 0 and not r.dsq and #(r.dtDue or {}) == 0 then
        Notify(admin, Msg("%s não tem punições.", r.name), 3)
        return false
    end

    local wasDsq = r.dsq
    r.penTime, r.penPos = 0, 0
    r.dtDue, r.dtRun = {}, false
    if r.dsq then
        r.dsq = false
        r.dnf = r.dnfBeforeDsq and true or false
        r.lastPos = nil                    -- evita um "cruzamento" falso a partir da posição antiga
    end

    Say(wasDsq and Msg("%s: desqualificação e punições canceladas.", r.name) or Msg("%s: punições canceladas.", r.name))
    Notify(r.ply, Msg("Suas punições foram removidas."), 2)
    if RL.SendPitState then RL.SendPitState(r) end

    RL.UpdateStandings()
    RL.BroadcastSync()
    return true
end

-- =====================================================================
--  PLACAR ESTILO STOCK CAR: número/sigla dos pilotos e logo
-- =====================================================================
-- Número e sigla ficam gravados por jogador (SteamID64) em data/race_league/drivers.json e valem para
-- todas as corridas. São replicados como NWVars do jogador ("rl_num", "rl_tag"): o cliente os lê direto.
RL.Drivers = RL.Drivers or {}      -- [chave] = { n = número, t = sigla personalizada (opcional), name = último apelido }

-- Chave estável do jogador. O prefixo impede que o JSON converta a chave (SteamID64) em número.
function RL.DriverKey(ply)
    if ply:IsBot() then return "bot:" .. ply:Nick() end
    return "sid:" .. tostring(ply:SteamID64() or ply:SteamID())
end

local DRIVERS_FILE = "race_league/drivers.json"

function RL.LoadDrivers()
    RL.Drivers = {}
    local raw = file.Read(DRIVERS_FILE, "DATA")
    local t = raw and util.JSONToTable(raw)
    if not istable(t) then return end
    for k, v in pairs(t) do
        if istable(v) then
            RL.Drivers[tostring(k)] = {
                n = tonumber(v.n), t = v.t and tostring(v.t) or nil, name = tostring(v.name or "?"),
            }
        end
    end
end

local function SaveDrivers()
    file.CreateDir("race_league")
    file.Write(DRIVERS_FILE, util.TableToJSON(RL.Drivers, true))
end

local function ApplyDriverNW(ply)
    if not IsValid(ply) then return end
    local d = RL.Drivers[RL.DriverKey(ply)]
    ply:SetNWInt("rl_num", d and d.n or -1)          -- -1 = sem número
    ply:SetNWString("rl_tag", d and d.t or "")       -- "" = sigla automática (a partir do apelido)
end

-- num = nil remove número e sigla do jogador. tag vazia = sigla automática.
function RL.SetDriver(admin, ply, num, tag)
    if not IsValid(ply) or not ply:IsPlayer() then
        Notify(admin, Msg("Jogador não encontrado."), 3)
        return false
    end

    local key = RL.DriverKey(ply)

    if num == nil then
        RL.Drivers[key] = nil
        SaveDrivers()
        ApplyDriverNW(ply)
        Notify(admin, Msg("%s: número e sigla removidos.", ply:Nick()), 1)
        return true
    end

    local n = math.Clamp(math.floor(num), 0, RL.MaxCarNumber)
    for _, o in ipairs(player.GetAll()) do
        if o ~= ply then
            local d = RL.Drivers[RL.DriverKey(o)]
            if d and d.n == n then
                Notify(admin, Msg("O número %d já é de %s.", n, o:Nick()), 3)
                return false
            end
        end
    end

    local t = RL.CleanTag(tag)
    RL.Drivers[key] = { n = n, t = (t ~= "") and t or nil, name = ply:Nick() }
    SaveDrivers()
    ApplyDriverNW(ply)
    Notify(admin, Msg("%s: número %d, sigla %s.", ply:Nick(), n,
        (t ~= "") and t or RL.DefaultTag(ply:Nick())), 2)
    return true
end

hook.Add("PlayerInitialSpawn", "RL_DriverNW", function(ply)
    timer.Simple(1, function() ApplyDriverNW(ply) end)
end)

RL.LoadDrivers()
for _, ply in ipairs(player.GetAll()) do ApplyDriverNW(ply) end

-- Logo do placar. Aceita: vazio (padrão), link https:// ou caminho de material (.png/.jpg) relativo a materials/.
-- Cada cliente baixa/abre a imagem sozinho; aqui só validamos e gravamos o convar replicado.
function RL.SetLogo(admin, src)
    src = string.Trim(tostring(src or ""))
    if #src > 240 then
        Notify(admin, Msg("Link/caminho muito longo (máximo 240 caracteres)."), 3)
        return false
    end

    if src ~= "" then
        local low   = string.lower(src)
        local isUrl = string.find(low, "^https://[^%s\"\\]+$") ~= nil
        local isPath = not isUrl
            and string.find(low, "^[%w_%-%./]+$") ~= nil
            and not string.find(src, "..", 1, true)
            and string.sub(src, 1, 1) ~= "/"
            and (string.find(low, "%.png$") ~= nil or string.find(low, "%.jpe?g$") ~= nil)
        if not (isUrl or isPath) then
            Notify(admin, Msg("Use um link https:// ou um caminho de imagem .png/.jpg (ex.: race_league/logo.png)."), 3)
            return false
        end
    end

    RL.cvLogo:SetString(src)
    Notify(admin, src == "" and Msg("Logo removida (volta ao padrão).") or Msg("Logo atualizada."), 2)
    return true
end

-- ------------------------------------------------------------------ mensagens da interface
local function ReadUidList()
    local all = net.ReadBool()
    local uids = {}
    if not all then
        for _ = 1, net.ReadUInt(8) do uids[#uids + 1] = net.ReadUInt(32) end
    end
    return all, uids
end

local function PlayersFromUids(all, uids)
    local set, out = {}, {}
    for _, id in ipairs(uids) do set[id] = true end
    for _, p in ipairs(player.GetAll()) do
        if all or set[p:UserID()] then out[#out + 1] = p end
    end
    return out
end

net.Receive("RL_Action", function(_, ply)
    if not IsValid(ply) then return end

    local now = CurTime()
    if (ply.RL_NextAction or 0) > now then return end
    ply.RL_NextAction = now + 0.2

    local act = net.ReadUInt(5)

    -- ações de qualquer jogador
    if act == A.SYNC then RL.SendSync(ply) return end
    if act == A.JOIN  then RL.Join(ply) return end
    if act == A.LEAVE then RL.Leave(ply) return end
    if act == A.DECLINE then
        RL.Invited[ply] = nil
        RL.BroadcastSync()
        return
    end

    -- ações de admin
    if not ply:IsAdmin() then return end

    if     act == A.START then RL.Start(ply)
    elseif act == A.RESET then RL.Reset()
    elseif act == A.END   then RL.EndRace()
    elseif act == A.CLEARREC then RL.ClearRecord()
    elseif act == A.CONFIG then
        local mode    = net.ReadUInt(2)
        local laps    = net.ReadUInt(7)
        local minutes = net.ReadUInt(8)
        local cut     = net.ReadBool()
        local invOnly = net.ReadBool()
        local cd      = net.ReadUInt(4)
        local session = net.ReadUInt(2)
        RL.Configure(ply, mode, laps, minutes, cut, invOnly, cd, session)
    elseif act == A.INVITE then
        RL.Invite(ply, PlayersFromUids(ReadUidList()))
    elseif act == A.ADD then
        if RL.Phase ~= S.LOBBY then Notify(ply, Msg("Só dá para adicionar pilotos antes da largada."), 3) return end
        for _, p in ipairs(PlayersFromUids(ReadUidList())) do RL.Join(p, true) end
    elseif act == A.KICK then
        for _, p in ipairs(PlayersFromUids(ReadUidList())) do RL.Kick(ply, p) end
    elseif act == A.DELCP then
        RL.RemoveCheckpoint(ply, net.ReadUInt(3))
    elseif act == A.FLIPCP then
        RL.FlipCheckpoint(ply, net.ReadUInt(3))
    elseif act == A.CLEARCPS then
        RL.ClearCheckpoints(ply)
    elseif act == A.GIVETOOL then
        RL.GiveTool(ply)
    elseif act == A.GATEH then
        RL.cvGateHeight:SetInt(math.Clamp(net.ReadUInt(12), 100, 2000))
    elseif act == A.YELLOW then
        local on = net.ReadBool()
        RL.SetYellow(ply, on, net.ReadString())
    elseif act == A.PENALTY then
        local uid  = net.ReadUInt(32)
        local kind = net.ReadUInt(3)
        local val  = net.ReadUInt(10)
        RL.Penalize(ply, RL.RacerByUid(uid), kind, val, net.ReadString())
    elseif act == A.CLEARPEN then
        RL.ClearPenalties(ply, RL.RacerByUid(net.ReadUInt(32)))
    elseif act == A.SETDRIVER then
        local uid    = net.ReadUInt(32)
        local hasNum = net.ReadBool()
        local num    = net.ReadUInt(10)
        RL.SetDriver(ply, Player(uid), hasNum and num or nil, net.ReadString())
    elseif act == A.SETLOGO then
        RL.SetLogo(ply, net.ReadString())
    elseif act == A.PITTOOL then
        RL.PitGiveTool(ply, net.ReadUInt(2))
    elseif act == A.PITDEL then
        RL.PitRemove(ply, net.ReadUInt(14))
    elseif act == A.PITFLIP then
        RL.PitFlip(ply, net.ReadUInt(14))
    elseif act == A.PITCFG then
        RL.PitConfigure(ply)
    elseif act == A.PITMOVE then
        local idx = net.ReadUInt(6)
        RL.PitMoveSlot(ply, idx, net.ReadBool())
    elseif act == A.P2PCFG then
        RL.P2PConfigure(ply)
    end
end)

-- comandos de chat:  !corrida (abre o menu)  !entrar  !sair
hook.Add("PlayerSay", "RL_ChatCommands", function(ply, text)
    local t = string.lower(string.Trim(text))
    if t == "!corrida" or t == "/corrida" or t == "!race" or t == "/race" then
        net.Start("RL_OpenMenu")
        net.Send(ply)
        return ""
    elseif t == "!entrar" or t == "!aceitar" or t == "!join" or t == "!accept" then
        RL.Join(ply)
        return ""
    elseif t == "!sair" or t == "!leave" then
        RL.Leave(ply)
        return ""
    end
end)

-- Bandeiras pelo chat (somente admin):
--   !amarela [motivo]   aciona a bandeira amarela      (também: !yellow)
--   !verde              libera a pista                  (também: !green)
hook.Add("PlayerSay", "RL_FlagCommands", function(ply, text)
    local cmd, arg = string.match(string.Trim(text), "^[!/]([%w_]+)%s*(.-)$")
    if not cmd then return end
    cmd = string.lower(cmd)

    local yellow = (cmd == "amarela" or cmd == "yellow")
    local green  = (cmd == "verde"   or cmd == "green")
    if not (yellow or green) then return end

    if not ply:IsAdmin() then
        Notify(ply, Msg("Apenas admins podem acionar as bandeiras."), 3)
        return ""
    end

    RL.SetYellow(ply, yellow, arg)
    return ""                               -- não mostra o comando no chat
end)

-- ------------------------------------------------------------------ comandos de console (opcionais; a interface faz tudo isso)
local function IsAdmin(ply) return IsValid(ply) and ply:IsAdmin() end

-- rl_cp <1-4> [largura] [altura]
concommand.Add("rl_cp", function(ply, _, args)
    if not IsAdmin(ply) then return end
    if not RL.PlaceCheckpoint(ply, args[1], args[2], args[3]) then
        Say(Msg("Uso: rl_cp <1-4> [largura] [altura]  (fique na pista, olhando no sentido da corrida)"), ply)
    end
end)

concommand.Add("rl_cp_remove", function(ply, _, args)
    if not IsAdmin(ply) then return end
    RL.RemoveCheckpoint(ply, math.floor(tonumber(args[1]) or 0))
end)

concommand.Add("rl_clear", function(ply)
    if not IsAdmin(ply) then return end
    RL.ClearCheckpoints(ply)
end)

concommand.Add("rl_save", function(ply)
    if not IsAdmin(ply) then return end
    RL.SaveLayout()
    Say(Msg("Pista salva para o mapa %s.", game.GetMap()), ply)
end)

concommand.Add("rl_laps", function(ply, _, args)
    if not IsAdmin(ply) then return end
    local n = tonumber(args[1])
    if not n then Say(Msg("Uso: rl_laps <1-%d>", RL.MaxLaps), ply) return end
    if RL.Phase ~= S.LOBBY then Say(Msg("Só dá para mudar as voltas antes da largada."), ply) return end
    RL.SetLaps(n)
    Say(Msg("Voltas: %d", RL.Laps), ply)
end)

-- rl_session <treino|classificacao|corrida>   (ou 1|2|3)  -  só antes da largada
local SESSION_ALIASES = {
    ["1"] = RL.Sess.PRACTICE, treino = RL.Sess.PRACTICE, practice = RL.Sess.PRACTICE, fp = RL.Sess.PRACTICE,
    ["2"] = RL.Sess.QUALI, classificacao = RL.Sess.QUALI, ["classificação"] = RL.Sess.QUALI, quali = RL.Sess.QUALI, qualy = RL.Sess.QUALI, qualifying = RL.Sess.QUALI,
    ["3"] = RL.Sess.RACE, corrida = RL.Sess.RACE, race = RL.Sess.RACE,
}

concommand.Add("rl_session", function(ply, _, args)
    if not IsAdmin(ply) then return end
    local want = SESSION_ALIASES[string.lower(tostring(args[1] or ""))]
    if not want then
        Say(Msg("Uso: rl_session <treino|classificacao|corrida>   (atual: %s)", SessM(RL.Session, "name")), ply)
        return
    end
    if RL.Phase ~= S.LOBBY then Say(Msg("Só dá para mudar o tipo de sessão antes da largada."), ply) return end
    RL.Session = want
    RL.BroadcastSync()
    Say(Msg("Tipo de sessão: %s", SessM(RL.Session, "name")), ply)
end)

concommand.Add("rl_record_reset", function(ply)
    if not IsAdmin(ply) then return end
    RL.ClearRecord()
    Say(Msg("Recorde da pista apagado."), ply)
end)

concommand.Add("rl_tool", function(ply)
    if not IsAdmin(ply) then return end
    RL.GiveTool(ply)
end)

concommand.Add("rl_join",  function(ply) RL.Join(ply) end)
concommand.Add("rl_leave", function(ply) RL.Leave(ply) end)
