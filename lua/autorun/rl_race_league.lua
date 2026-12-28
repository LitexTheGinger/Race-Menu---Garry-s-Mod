-- =====================================================================
--  RACE LEAGUE  -  contador de voltas, checkpoints e classificação ao vivo
--  Carregador (roda no servidor e no cliente) + constantes compartilhadas
-- =====================================================================
RL = RL or {}

-- Idiomas (inglês / português): carregado primeiro, o resto do addon usa RL.M / RL.L.
if SERVER then
    AddCSLuaFile("rl_race/sh_lang.lua")
    AddCSLuaFile("rl_race/sh_lang_en.lua")
end
include("rl_race/sh_lang.lua")
include("rl_race/sh_lang_en.lua")

RL.MinCP      = 2      -- mínimo de checkpoints (CP1 = largada/chegada)
RL.MaxCP      = 4      -- máximo de checkpoints
RL.MaxLaps    = 99
RL.MaxMinutes = 180    -- duração máxima da corrida por tempo
RL.MaxRacers  = 32

RL.State    = { LOBBY = 1, COUNTDOWN = 2, RACING = 3, FINISHED = 4 }
RL.ModeType = { LAPS = 1, TIME = 2 }

-- Tipo de sessão (o admin escolhe na aba Configurar):
--   PRACTICE = treino          (por tempo; o placar é ordenado pela MELHOR VOLTA)
--   QUALI    = classificação   (por tempo; o placar é ordenado pela MELHOR VOLTA; o resultado é o grid)
--   RACE     = corrida         (por voltas ou por tempo; o placar é ordenado pela posição na pista)
-- Cabe em 2 bits na rede (1 a 3).
RL.Sess = { PRACTICE = 1, QUALI = 2, RACE = 3 }

-- Textos por sessão, no gênero certo (o texto muda conforme o idioma; veja RL.SessM em sh_lang.lua):
--   pt:  name = "Treino"   art = "o treino"   of = "do treino"   at = "no treino"
--        this = "Este treino"   ended = "Treino encerrado"   full = "O treino está lotado."
--        caps = "TREINO"   capsof = "DO TREINO"   (maiúsculas escritas à mão: string.upper não
--        converte letras acentuadas em UTF-8)
--   en:  of / at / capsof vêm sem "do/no": "You left practice", "LEAVE PRACTICE".
RL.SessionText = {
    pt = {
        [RL.Sess.PRACTICE] = { name = "Treino",        art = "o treino",        of = "do treino",        at = "no treino",
                               this = "Este treino",        ended = "Treino encerrado",        full = "O treino está lotado.",
                               caps = "TREINO",        capsof = "DO TREINO" },
        [RL.Sess.QUALI]    = { name = "Classificação", art = "a classificação", of = "da classificação", at = "na classificação",
                               this = "Esta classificação", ended = "Classificação encerrada", full = "A classificação está lotada.",
                               caps = "CLASSIFICAÇÃO", capsof = "DA CLASSIFICAÇÃO" },
        [RL.Sess.RACE]     = { name = "Corrida",       art = "a corrida",       of = "da corrida",       at = "na corrida",
                               this = "Esta corrida",       ended = "Corrida encerrada",       full = "A corrida está lotada.",
                               caps = "CORRIDA",       capsof = "DA CORRIDA" },
    },
    en = {
        [RL.Sess.PRACTICE] = { name = "Practice",   art = "practice",   of = "practice",   at = "practice",
                               this = "This practice session",   ended = "Practice ended",   full = "The practice session is full.",
                               caps = "PRACTICE",   capsof = "PRACTICE" },
        [RL.Sess.QUALI]    = { name = "Qualifying", art = "qualifying", of = "qualifying", at = "qualifying",
                               this = "This qualifying session", ended = "Qualifying ended", full = "The qualifying session is full.",
                               caps = "QUALIFYING", capsof = "QUALIFYING" },
        [RL.Sess.RACE]     = { name = "Race",       art = "the race",   of = "the race",   at = "the race",
                               this = "This race",               ended = "Race ended",       full = "The race is full.",
                               caps = "RACE",       capsof = "RACE" },
    },
}

-- Texto da sessão no idioma pedido (padrão: o idioma atual do jogador).
function RL.SessionTxt(sess, key, lang)
    local set = RL.SessionText[lang or RL.CurLang] or RL.SessionText[RL.SourceLang]
    local t = set[sess] or set[RL.Sess.RACE]
    return t[key]
end

-- Treino e classificação valem a melhor volta (a corrida vale a posição na pista).
function RL.IsBestLapSession(sess)
    return sess == RL.Sess.PRACTICE or sess == RL.Sess.QUALI
end

-- Mensagens cliente -> servidor (RL_Action): o primeiro campo é sempre um destes códigos.
RL.Action = {
    SYNC = 0, JOIN = 1, LEAVE = 2, START = 3, RESET = 4, END = 5,
    CONFIG = 6, INVITE = 7, ADD = 8, KICK = 9,
    DELCP = 10, FLIPCP = 11, CLEARCPS = 12, GIVETOOL = 13, GATEH = 14,
    DECLINE = 15, CLEARREC = 16,
    YELLOW = 17, PENALTY = 18, CLEARPEN = 19,      -- bandeira amarela e punições (admin)
    SETDRIVER = 20, SETLOGO = 21,                  -- placar estilo Stock Car: número/sigla do piloto e logo (admin)
    PITTOOL = 22, PITDEL = 23, PITCFG = 24, PITFLIP = 25,   -- pit: ferramenta, apagar, ajustes e inverter sentido (admin)
    P2PCFG = 26,                                            -- Push to Pass: ajustes (admin)
    PITMOVE = 27,                                           -- pit: sobe/desce um piloto na ordem das vagas (admin)
    -- (o tipo de sessão viaja dentro da ação CONFIG; não precisa de código próprio)
}

-- Tipos de punição aplicáveis a um piloto (menu: aba "Bandeira e Punições").
RL.PenKind = { TIME = 1, POS = 2, DSQ = 3, DT = 4 }       -- DT = drive-through (passar pelo pitlane sem parar)
RL.MaxPenSeconds   = 600     -- máximo de segundos por punição de tempo
RL.MaxPenPositions = 20      -- máximo de posições por punição de posição
RL.MaxDriveThrough = 5       -- máximo de drive-throughs pendentes por piloto

-- ------------------------------------------------------------------ placar estilo Stock Car
RL.MaxCarNumber = 999        -- número do carro: 0 a 999

-- Logo do placar: link https:// de uma imagem PNG/JPG, ou caminho de material (ex.: race_league/logo.png).
-- Vazio = usa materials/race_league/logo.png se o arquivo existir. Replicado: todos os jogadores veem a mesma logo.
RL.cvLogo = CreateConVar("rl_logo", "", bit.bor(FCVAR_ARCHIVE, FCVAR_REPLICATED),
    "Logo do placar estilo Stock Car: link https:// (PNG/JPG) ou caminho de material.")

-- Sigla de 3 letras do piloto (ex.: "FBA"): maiúsculas A-Z/0-9, sem acento, no máximo 3 caracteres.
local ACCENTS = {
    ["á"] = "a", ["à"] = "a", ["â"] = "a", ["ã"] = "a", ["ä"] = "a",
    ["é"] = "e", ["è"] = "e", ["ê"] = "e", ["ë"] = "e",
    ["í"] = "i", ["ì"] = "i", ["î"] = "i", ["ï"] = "i",
    ["ó"] = "o", ["ò"] = "o", ["ô"] = "o", ["õ"] = "o", ["ö"] = "o",
    ["ú"] = "u", ["ù"] = "u", ["û"] = "u", ["ü"] = "u",
    ["ç"] = "c", ["ñ"] = "n",
    ["Á"] = "A", ["À"] = "A", ["Â"] = "A", ["Ã"] = "A", ["Ä"] = "A",
    ["É"] = "E", ["È"] = "E", ["Ê"] = "E", ["Ë"] = "E",
    ["Í"] = "I", ["Ì"] = "I", ["Î"] = "I", ["Ï"] = "I",
    ["Ó"] = "O", ["Ò"] = "O", ["Ô"] = "O", ["Õ"] = "O", ["Ö"] = "O",
    ["Ú"] = "U", ["Ù"] = "U", ["Û"] = "U", ["Ü"] = "U",
    ["Ç"] = "C", ["Ñ"] = "N",
}

function RL.CleanTag(s)
    s = tostring(s or "")
    s = string.gsub(s, "\195[\128-\191]", function(ch) return ACCENTS[ch] or "" end)   -- letras acentuadas (UTF-8)
    s = string.gsub(s, "[^%w]", "")
    return string.sub(string.upper(s), 1, 3)
end

-- Sigla automática, a partir do apelido: ignora [TAGS] e (parênteses). "[BR] João Silva" -> "JOA".
function RL.DefaultTag(name)
    local s = tostring(name or "")
    s = string.gsub(s, "%b[]", "")
    s = string.gsub(s, "%b()", "")
    local t = RL.CleanTag(s)
    if t == "" then t = RL.CleanTag(name) end
    return t ~= "" and t or "???"
end

RL.MinGateWidth = 100
RL.MaxGateWidth = 4000

-- Altura padrão dos portais criados com a ferramenta (o admin muda no menu, aba Pista).
RL.cvGateHeight = CreateConVar("rl_gate_height", "400", bit.bor(FCVAR_ARCHIVE, FCVAR_REPLICATED),
    "Altura mínima (unidades) dos checkpoints criados com a ferramenta.", 100, 2000)

-- Escala de velocidade: 1 unidade = 1 polegada (0,0254 m). É a mesma da HUD de corrida e da opção "velocidade real"
-- do simfphys, então os km/h do limite do pit e dos menus batem com os km/h que o piloto vê na HUD.
RL.UnitsToMeters = 0.0254
RL.UpsToKmh      = RL.UnitsToMeters * 3.6      -- unidades/s -> km/h  (0,09144)

-- =====================================================================
--  PIT, PITLANE E PNEUS  (constantes e funções compartilhadas)
-- =====================================================================
-- Tipos de zona de pit (entidade rl_pitzone):
--   ENTRY / EXIT = linhas (portais, como os checkpoints) que marcam o início e o fim do pitlane
--   ROW          = a FILEIRA de pit: um único retângulo no chão, dividido em vagas iguais (uma por piloto inscrito)
RL.PitKind = { ENTRY = 1, EXIT = 2, ROW = 3 }

-- Itens do menu de pit (ordem da lista na tela). O plano é uma máscara de bits: bit (item - 1).
-- PENALTY não é um serviço no carro: é a punição de tempo CUMPRIDA dentro do pit stop (o carro fica parado pelo tempo
-- da punição antes de qualquer trabalho, como na F1). Quem não marca, soma a punição ao tempo final.
RL.PitItem      = { TIRE_FL = 1, TIRE_FR = 2, TIRE_RL = 3, TIRE_RR = 4, FUEL = 5, REPAIR = 6, PENALTY = 7 }
RL.PitItemCount = 7
RL.PitItemName  = {
    "Pneu dianteiro esquerdo", "Pneu dianteiro direito",
    "Pneu traseiro esquerdo",  "Pneu traseiro direito",
    "Reabastecer",             "Consertar o carro",
    "Cumprindo a punição de tempo",
}
-- Os pneus 1..4 seguem a ordem das rodas do simfphys (1 = diant. esq., 2 = diant. dir., 3 = tras. esq., 4 = tras. dir.).
-- Carros de 6 rodas: as rodas 5 e 6 usam o desgaste dos pneus traseiros (3 e 4).

RL.PitBoxHeight  = 220      -- altura (acima do chão) em que o carro conta como "dentro" da vaga
RL.PitRowMinAim = 50        -- distância mínima entre os 2 cliques da fileira (o 2º clique só dá a direção)

local CV_FLAGS = bit.bor(FCVAR_ARCHIVE, FCVAR_REPLICATED)
RL.cvPitSpeed      = CreateConVar("rl_pit_speed", "60", CV_FLAGS,
    "Limite de velocidade (km/h) dentro do pitlane.", 20, 200)
RL.cvPitTireTime   = CreateConVar("rl_pit_tire_time", "3", CV_FLAGS,
    "Segundos para trocar cada pneu no pit stop (também é o tempo por roda danificada ao consertar).", 0.5, 30)
RL.cvPitFuelTime   = CreateConVar("rl_pit_fuel_time", "8", CV_FLAGS,
    "Segundos para encher o tanque do zero (proporcional ao que falta).", 0, 60)
RL.cvPitRepairTime = CreateConVar("rl_pit_repair_time", "10", CV_FLAGS,
    "Segundos para consertar o carro com a vida zerada (proporcional ao dano).", 0, 60)
RL.cvTireWear      = CreateConVar("rl_tire_wear", "1", CV_FLAGS,
    "1 = os pneus desgastam durante a corrida e perdem aderência.", 0, 1)
RL.cvTireLife      = CreateConVar("rl_tire_life", "8", CV_FLAGS,
    "Minutos que um jogo de pneus dura em ritmo normal de corrida.", 1, 60)
RL.cvTireMinGrip   = CreateConVar("rl_tire_mingrip", "55", CV_FLAGS,
    "Aderência (%) que sobra com o pneu totalmente gasto.", 20, 95)

-- Tamanho das vagas da fileira de pit (unidades). Cada piloto ganha uma vaga de rl_pit_slot_length x rl_pit_slot_width
-- e entre uma vaga e a seguinte sobram rl_pit_slot_gap unidades. A fileira cresce só no comprimento: N pilotos
-- = N x (comprimento + folga). Ex.: 5 pilotos com 200 x 200 e folga 50  ->  fileira de 1250 x 200.
RL.cvPitSlotLen    = CreateConVar("rl_pit_slot_length", "200", CV_FLAGS,
    "Comprimento de cada vaga da fileira de pit (ao longo da fileira).", 100, 600)
RL.cvPitSlotWid    = CreateConVar("rl_pit_slot_width", "200", CV_FLAGS,
    "Largura de cada vaga da fileira de pit (e da fileira inteira).", 100, 600)
RL.cvPitSlotGap    = CreateConVar("rl_pit_slot_gap", "50", CV_FLAGS,
    "Folga entre uma vaga e a seguinte.", 0, 200)

-- Drive-through: o piloto tem rl_dt_laps voltas para passar pelo pitlane sem parar (0 = sem prazo). Se o prazo vencer
-- (ou a corrida acabar para ele) sem cumprir, a punição vira rl_dt_time segundos no tempo final.
RL.cvDtLaps        = CreateConVar("rl_dt_laps", "3", CV_FLAGS,
    "Voltas que o piloto tem para cumprir um drive-through (0 = sem prazo).", 0, 10)
RL.cvDtTime        = CreateConVar("rl_dt_time", "20", CV_FLAGS,
    "Segundos somados ao tempo final quando o drive-through não é cumprido.", 0, 120)

-- =====================================================================
--  PUSH TO PASS (P2P)
-- =====================================================================
-- O piloto liga o P2P com uma tecla: durante rl_p2p_duration segundos o motor ganha rl_p2p_hp cavalos a mais
-- (a conta de HP é a do próprio simfphys). Cada piloto tem rl_p2p_count usos por corrida e, depois de usar,
-- precisa esperar rl_p2p_cooldown segundos para usar de novo. A HUD (botão PUSH) mostra o estado.
RL.cvP2PEnabled  = CreateConVar("rl_p2p_enabled", "1", CV_FLAGS,
    "1 = Push to Pass ligado nas corridas.", 0, 1)
RL.cvP2PCount    = CreateConVar("rl_p2p_count", "5", CV_FLAGS,
    "Quantos Push to Pass cada piloto tem por corrida.", 1, 99)
RL.cvP2PDuration = CreateConVar("rl_p2p_duration", "15", CV_FLAGS,
    "Segundos de duração de cada Push to Pass.", 1, 120)
RL.cvP2PCooldown = CreateConVar("rl_p2p_cooldown", "120", CV_FLAGS,
    "Segundos de espera, depois de usar um Push to Pass, até poder usar o próximo.", 0, 600)
RL.cvP2PHP       = CreateConVar("rl_p2p_hp", "10", CV_FLAGS,
    "Cavalos (HP) a mais no motor enquanto o Push to Pass está ligado.", 1, 300)

-- Chave estável do jogador (a mesma usada em data/race_league/drivers.json). Serve para ligar a vaga da fileira de pit ao piloto.
function RL.PlayerKey(ply)
    if ply:IsBot() then return "bot:" .. ply:Nick() end
    return "sid:" .. tostring(ply:SteamID64() or ply:SteamID())
end

-- Aderência (multiplicador de 0 a 1) de um pneu com durabilidade d (0 = gasto, 1 = novo).
-- A perda é suave no começo e acelera quando o pneu está acabando.
function RL.TireGrip(d, minGrip)
    d = math.Clamp(tonumber(d) or 1, 0, 1)
    minGrip = math.Clamp(tonumber(minGrip) or 0.55, 0.05, 1)
    return minGrip + (1 - minGrip) * (1 - (1 - d) ^ 2.2)
end

-- Monta a lista de serviços de um pit stop a partir do plano (máscara de bits do menu).
-- fuelSecs / repairSecs = tempo necessário para encher / consertar AGORA; negativo = nada a fazer (o item é ignorado).
-- penSecs = segundos de punição de tempo que o piloto tem para cumprir (o item PENALTY só entra se for > 0).
-- Retorna { {item = n, secs = s}, ... } na ordem em que são executados, e o tempo total.
function RL.PitServiceList(plan, fuelSecs, repairSecs, penSecs)
    local list, total = {}, 0
    -- a punição vem ANTES de qualquer trabalho no carro
    if bit.band(plan, bit.lshift(1, RL.PitItem.PENALTY - 1)) ~= 0 and (penSecs or 0) > 0 then
        list[#list + 1] = { item = RL.PitItem.PENALTY, secs = penSecs }
        total = total + penSecs
    end
    local tt = RL.cvPitTireTime:GetFloat()
    for i = 1, 4 do
        if bit.band(plan, bit.lshift(1, i - 1)) ~= 0 then
            list[#list + 1] = { item = i, secs = tt }
            total = total + tt
        end
    end
    if bit.band(plan, bit.lshift(1, RL.PitItem.FUEL - 1)) ~= 0 and (fuelSecs or -1) >= 0 then
        list[#list + 1] = { item = RL.PitItem.FUEL, secs = fuelSecs }
        total = total + fuelSecs
    end
    if bit.band(plan, bit.lshift(1, RL.PitItem.REPAIR - 1)) ~= 0 and (repairSecs or -1) >= 0 then
        list[#list + 1] = { item = RL.PitItem.REPAIR, secs = repairSecs }
        total = total + repairSecs
    end
    return list, total
end

-- Tamanho das vagas (lido das convars; o servidor e os clientes enxergam os mesmos valores).
function RL.PitSlotSizes()
    return RL.cvPitSlotLen:GetFloat(), RL.cvPitSlotWid:GetFloat(), RL.cvPitSlotGap:GetFloat()
end

-- Cada vaga ocupa uma "célula" de (comprimento + folga); a vaga fica centrada na célula, então sobra folga/2 em cada
-- ponta e a distância entre duas vagas vizinhas é a folga inteira. Comprimento total = n x célula (n = 0 desenha 1 vaga).
function RL.PitRowLength(n)
    local len, _, gap = RL.PitSlotSizes()
    return math.max(n or 0, 1) * (len + gap)
end

--[[
    Monta a fileira a partir dos 2 pontos clicados com a ferramenta:
      * o 1º clique é o MEIO da borda inicial da fileira (onde começa a vaga 1);
      * o 2º clique só dá a DIREÇÃO em que as vagas se alinham (a distância não importa);
      * a largura fica centrada na linha, metade para cada lado.
    n = quantos pilotos estão inscritos (a fileira cresce conforme n).
    Retorna {start, forward, right, yaw, length, width, center, n}  ou  nil, "motivo".
]]
function RL.PitRowFromPoints(a, b, n)
    local dx, dy = b.x - a.x, b.y - a.y
    local d = math.sqrt(dx * dx + dy * dy)
    if d < RL.PitRowMinAim then
        return nil, RL.M("Os dois pontos estão muito perto: o 2º clique define a direção da fileira (mín. %d).", RL.PitRowMinAim)
    end

    local fwd   = Vector(dx / d, dy / d, 0)
    local right = Vector(dy / d, -dx / d, 0)
    local _, wid = RL.PitSlotSizes()
    local length = RL.PitRowLength(n)
    local start  = Vector(a.x, a.y, a.z)                   -- no nível do chão

    return {
        start = start, forward = fwd, right = right, yaw = math.deg(math.atan2(dy, dx)),
        length = length, width = wid, n = math.max(n or 0, 1),
        center = start + fwd * (length * 0.5),
    }
end

-- Centro da vaga i (1 = a primeira) de uma fileira (entidade rl_pitzone do tipo ROW).
function RL.PitSlotCenter(row, i)
    local len, _, gap = RL.PitSlotSizes()
    return row:GetPos() + row:GetForward() * ((i - 0.5) * (len + gap))
end

-- Dimensões da vaga: devolve centro, vetor "frente" (ao longo da fileira), vetor "direita", comprimento e largura.
function RL.PitSlotRect(row, i)
    local len, wid = RL.PitSlotSizes()
    return RL.PitSlotCenter(row, i), row:GetForward(), row:GetRight(), len, wid
end

-- O ponto p está dentro da vaga i da fileira?
function RL.PointInSlot(row, i, p)
    if not i or i < 1 then return false end
    local len, wid = RL.PitSlotSizes()
    local rel = p - RL.PitSlotCenter(row, i)
    if math.abs(rel:Dot(row:GetForward())) > len * 0.5 then return false end
    if math.abs(rel:Dot(row:GetRight()))   > wid * 0.5 then return false end
    return rel.z >= -64 and rel.z <= row:GetGateHeight()
end

--[[
    Ordem dos checkpoints numa volta:  2, 3, ..., N, 1
    (o piloto larga ATRÁS da linha do CP1; a volta fecha ao cruzar o CP1 de novo)

    "checks" = quantos checkpoints válidos o piloto já passou na corrida inteira.
    Com N checkpoints, cada volta tem N cruzamentos válidos.
]]
function RL.NextIndex(checks, n)
    return ((checks % n) + 1) % n + 1
end

function RL.LapOf(checks, n)
    return math.floor(checks / n) + 1
end

function RL.FormatTime(t)
    if not t or t <= 0 then return "--:--.---" end
    local m = math.floor(t / 60)
    local s = t - m * 60
    return string.format("%d:%06.3f", m, s)
end

-- Primeiro número livre entre 1 e MaxCP, dada a máscara de checkpoints existentes (bit i-1 = CPi).
function RL.FirstFree(mask)
    for i = 1, RL.MaxCP do
        if bit.band(mask, bit.lshift(1, i - 1)) == 0 then return i end
    end
end

-- Raio da ferramenta: ignora jogadores, NPCs e tudo que se move (carros, props soltos),
-- então os pontos caem no chão/paredes e não em cima de um carro parado na pista.
function RL.ToolTrace(ply)
    local start = ply:EyePos()
    return util.TraceLine({
        start  = start,
        endpos = start + ply:GetAimVector() * 8000,
        mask   = MASK_SOLID,
        filter = function(ent)
            if ent == ply then return false end
            if ent:IsWorld() then return true end
            if ent:IsPlayer() or ent:IsNPC() or ent:IsVehicle() then return false end
            local phys = ent:GetPhysicsObject()
            if IsValid(phys) and phys:IsMotionEnabled() then return false end
            return true
        end,
    })
end

--[[
    Monta um checkpoint a partir dos 2 pontos clicados com a ferramenta.

      * LARGURA = distância horizontal entre os pontos (A e B ficam nas duas bordas da pista).
      * ALTURA  = a maior entre a altura padrão (rl_gate_height) e a diferença de altura dos pontos (+80).
      * SENTIDO = perpendicular à linha A-B, escolhida assim:
                    1) para onde o jogador está olhando;
                    2) se ele olha ao longo da linha, para longe do lado em que ele está.
        (se ainda assim ficar ao contrário, o menu tem o botão INVERTER)

    Retorna uma tabela {center, yaw, width, height, forward, line}  ou  nil, "motivo".
]]
function RL.GateFromPoints(a, b, eyePos, aim, defaultH)
    local dx, dy = b.x - a.x, b.y - a.y
    local width = math.sqrt(dx * dx + dy * dy)
    if width < RL.MinGateWidth then
        return nil, RL.M("Pontos muito próximos (largura mínima %d).", RL.MinGateWidth)
    end
    if width > RL.MaxGateWidth then
        return nil, RL.M("Pontos muito distantes (largura máxima %d).", RL.MaxGateWidth)
    end

    local lx, ly = dx / width, dy / width     -- ao longo da linha (largura)
    local nx, ny = -ly, lx                    -- perpendicular candidata ("frente")

    local alen = math.sqrt(aim.x * aim.x + aim.y * aim.y)
    local dot = (alen > 0) and ((nx * aim.x + ny * aim.y) / alen) or 0
    if math.abs(dot) < 0.3 then
        -- olhando ao longo da linha: vale o lado em que o jogador está
        dot = nx * ((a.x + b.x) * 0.5 - eyePos.x) + ny * ((a.y + b.y) * 0.5 - eyePos.y)
    end
    if dot < 0 then nx, ny = -nx, -ny end

    local zMin   = math.min(a.z, b.z) - 40
    local height = math.max(defaultH or 400, math.abs(b.z - a.z) + 80)

    return {
        center  = Vector((a.x + b.x) * 0.5, (a.y + b.y) * 0.5, zMin + height * 0.5),
        yaw     = math.deg(math.atan2(ny, nx)),
        width   = width,
        height  = height,
        forward = Vector(nx, ny, 0),
        line    = Vector(lx, ly, 0),
    }
end

if SERVER then
    AddCSLuaFile("rl_race/cl_race.lua")
    AddCSLuaFile("rl_race/cl_pit.lua")
    AddCSLuaFile("rl_race/cl_p2p.lua")
    AddCSLuaFile("rl_race/cl_lang.lua")
    include("rl_race/sv_race.lua")
    include("rl_race/sv_pit.lua")
    include("rl_race/sv_p2p.lua")
else
    include("rl_race/cl_race.lua")
    include("rl_race/cl_pit.lua")
    include("rl_race/cl_p2p.lua")
    include("rl_race/cl_lang.lua")
end
