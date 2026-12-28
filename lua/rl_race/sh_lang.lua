-- =====================================================================
--  sh_lang.lua  -  idiomas do Race League (inglês dos EUA e português do Brasil)
--
--  COMO FUNCIONA
--    * Os textos do código estão escritos em PORTUGUÊS, e o próprio texto é a chave da tradução
--      (como no gettext). O inglês fica na tabela RL.Tr.en (arquivo sh_lang_en.lua): "texto em português" = "English text".
--      Texto sem tradução aparece em português, nunca some nem dá erro.
--    * Quem traduz é sempre o CLIENTE, no idioma que o jogador escolheu (convar rl_lang). O servidor não precisa saber
--      o idioma de ninguém: ele monta MENSAGENS (RL.M) e as envia como dados; cada jogador as lê no seu idioma.
--
--  USO
--    RL.L("Volta %d", n)                 cliente: texto traduzido na hora (HUD, menus)
--    RL.M("%s bateu o recorde", nome)    qualquer lado: mensagem traduzível (servidor -> RL.Notify / RL.Say / RL_Sync)
--    RL.SessM(sess, "of")                nome da sessão (treino / classificação / corrida) no gênero e idioma certos
--    RL.Text(msg [, lang])               mensagem -> texto no idioma (padrão: o do jogador)
--    RL.WriteMsg(msg) / RL.ReadMsg()     mensagem na rede
--  Os argumentos de uma mensagem podem ser texto, número ou outras mensagens (RL.M / RL.SessM).
-- =====================================================================
RL = RL or {}

local unpack = unpack or table.unpack

-- Idiomas disponíveis (o primeiro é o padrão). flag = bandeira desenhada na tela de escolha (cl_lang.lua).
RL.Languages = {
    { id = "en", name = "English (US)",       flag = "us" },
    { id = "pt", name = "Português (Brasil)", flag = "br" },
}
RL.DefaultLang = "en"
RL.SourceLang  = "pt"           -- idioma em que os textos do código foram escritos
RL.Tr          = RL.Tr or { en = {} }
RL.MissingTr   = RL.MissingTr or {}      -- textos pedidos em inglês que não têm tradução (o teste de cobertura usa isto)

function RL.IsLang(id)
    for _, l in ipairs(RL.Languages) do
        if l.id == id then return true end
    end
    return false
end

RL.CurLang = RL.CurLang or RL.DefaultLang

-- Idioma em uso (no servidor, é sempre o padrão: o servidor não escolhe idioma).
function RL.Lang()
    return RL.CurLang
end

-- Troca o idioma do jogador (cliente). chosen = true marca que ele já escolheu (a tela de escolha não volta a aparecer).
function RL.SetLang(id, chosen)
    if not RL.IsLang(id) then return false end
    RL.CurLang = id
    if RL.cvLang and RL.cvLang.SetString then RL.cvLang:SetString(id) end
    if chosen and RL.cvLangSet and RL.cvLangSet.SetString then RL.cvLangSet:SetString("1") end
    if hook and hook.Run then hook.Run("RL_LanguageChanged", id) end
    return true
end

-- Texto sem letras (só %s, números e pontuação, como "%s  (%s)") é igual em qualquer idioma.
local neutral = {}
local function IsNeutral(txt)
    local v = neutral[txt]
    if v == nil then
        local bare = string.gsub(txt, "%%[%-%d%.]*[sdfi]", "")
        v = not string.find(bare, "[%a\128-\255]")
        neutral[txt] = v
    end
    return v
end

-- Tradução de um texto: português = o próprio texto; outro idioma = tabela RL.Tr[idioma].
function RL.Translate(txt, lang)
    lang = lang or RL.CurLang
    if lang == RL.SourceLang then return txt end
    local t = RL.Tr[lang]
    local s = t and t[txt]
    if s == nil then
        if not IsNeutral(txt) then RL.MissingTr[txt] = true end
        return txt
    end
    return s
end

-- ------------------------------------------------------------------ mensagens
local MsgMT = {}
MsgMT.__index = MsgMT
MsgMT.__tostring = function(m) return RL.Text(m) end
-- Uma mensagem esquecida numa concatenação ("..") vira texto no idioma atual em vez de dar erro.
MsgMT.__concat = function(a, b)
    return (type(a) == "table" and RL.Text(a) or tostring(a)) .. (type(b) == "table" and RL.Text(b) or tostring(b))
end
RL.MsgMeta = MsgMT

-- Mensagem traduzível: fmt é o texto em português (pode ter %s / %d); os argumentos não podem ser nil.
function RL.M(fmt, ...)
    return setmetatable({ fmt = fmt, args = { ... }, n = select("#", ...) }, MsgMT)
end

-- Junta mensagens e textos, na ordem: RL.MCat(RL.M("Volta"), " 3") -> "Volta 3" / "Lap 3". Quem tem palavras deve ser RL.M.
function RL.MCat(...)
    local n = select("#", ...)
    return setmetatable({ fmt = string.rep("%s", n), args = { ... }, n = n }, MsgMT)
end

-- Nome da sessão (treino / classificação / corrida): key = name, art, of, at, this, ended, full, caps, capsof.
function RL.SessM(sess, key)
    return setmetatable({ sess = sess, key = key }, MsgMT)
end

function RL.IsMsg(v)
    return type(v) == "table" and getmetatable(v) == MsgMT
end

-- Mensagem -> texto. Texto comum passa como está; números viram texto.
-- Aplica o formato (texto com %s/%d, ou uma FUNÇÃO que monta o texto, usada
-- por traduções que precisam de lógica, como ordinais "1st/2nd/3rd").
local function Render(fmt, a, n)
    if type(fmt) == "function" then
        local ok, out = pcall(fmt, unpack(a, 1, n))
        return ok and tostring(out) or ""
    end
    if n == 0 then
        if string.find(fmt, "%", 1, true) then                 -- "%%" vira "%"
            local ok, out = pcall(string.format, fmt)
            if ok then return out end
        end
        return fmt
    end
    local ok, out = pcall(string.format, fmt, unpack(a, 1, n))
    return ok and out or fmt
end

function RL.Text(m, lang)
    if m == nil then return "" end
    if type(m) ~= "table" then return tostring(m) end
    lang = lang or RL.CurLang

    if m.sess then return RL.SessionTxt(m.sess, m.key, lang) or "" end

    local fmt = RL.Translate(m.fmt, lang)
    local n = m.n or 0
    local a = {}
    for i = 1, n do
        local v = m.args[i]
        if type(v) == "table" then v = RL.Text(v, lang) end
        a[i] = v
    end
    return Render(fmt, a, n)
end

-- Atalho do cliente: RL.L("Volta %d", 3). Mesma regra de RL.Text, sem criar uma mensagem.
function RL.L(fmt, ...)
    local s = RL.Translate(fmt, RL.CurLang)
    local n = select("#", ...)
    local a = { ... }
    for i = 1, n do
        if type(a[i]) == "table" then a[i] = RL.Text(a[i]) end
    end
    return Render(s, a, n)
end

-- ------------------------------------------------------------------ mensagens na rede
-- Cada nó: tipo (2 bits) + conteúdo.  0 = texto, 1 = número, 2 = mensagem (fmt + argumentos), 3 = nome de sessão.
local T_STR, T_NUM, T_MSG, T_SESS = 0, 1, 2, 3
RL.MaxMsgArgs  = 15
RL.MaxMsgDepth = 4

local function WriteNode(m, depth)
    if type(m) == "table" and m.sess then
        net.WriteUInt(T_SESS, 2)
        net.WriteUInt(m.sess, 2)
        net.WriteString(m.key)
    elseif type(m) == "table" and m.fmt and depth < RL.MaxMsgDepth then
        net.WriteUInt(T_MSG, 2)
        net.WriteString(m.fmt)
        local n = math.min(m.n or 0, RL.MaxMsgArgs)
        net.WriteUInt(n, 4)
        for i = 1, n do WriteNode(m.args[i], depth + 1) end
    elseif type(m) == "number" then
        net.WriteUInt(T_NUM, 2)
        net.WriteFloat(m)
    else
        net.WriteUInt(T_STR, 2)
        net.WriteString(type(m) == "table" and RL.Text(m) or tostring(m == nil and "" or m))
    end
end

local function ReadNode(depth)
    local t = net.ReadUInt(2)
    if t == T_NUM then return net.ReadFloat() end
    if t == T_SESS then
        local sess = net.ReadUInt(2)
        return RL.SessM(sess, net.ReadString())
    end
    if t == T_MSG then
        local fmt = net.ReadString()
        local n = net.ReadUInt(4)
        local args = {}
        for i = 1, n do args[i] = ReadNode(depth + 1) end     -- (o escritor nunca passa de MaxMsgDepth níveis)
        return setmetatable({ fmt = fmt, args = args, n = n }, MsgMT)
    end
    return net.ReadString()
end

function RL.WriteMsg(m) WriteNode(m, 1) end
function RL.ReadMsg() return ReadNode(1) end
