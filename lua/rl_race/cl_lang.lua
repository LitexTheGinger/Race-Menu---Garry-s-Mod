-- =====================================================================
--  cl_lang.lua  -  escolha do idioma (cliente): tela com as bandeiras, seletor da aba Opções e comando rl_language
--
--  * O padrão é INGLÊS (EUA). Na primeira vez que o jogador entra no servidor aparece uma tela com duas bandeiras
--    (EUA / Brasil); a escolha fica gravada (convars rl_lang e rl_lang_set) e vale nas próximas vezes.
--  * Dá para trocar a qualquer hora: aba Opções do menu da corrida, ou o comando  rl_language  (sem argumento abre a
--    tela de escolha;  rl_language en  /  rl_language pt  troca direto).
--  * As bandeiras são desenhadas por código (retângulos e polígonos): não dependem de nenhum arquivo de imagem.
-- =====================================================================
local L = RL.L

-- ------------------------------------------------------------------ bandeiras
local function Rect(x, y, w, h, c)
    surface.SetDrawColor(c[1], c[2], c[3], c[4] or 255)
    surface.DrawRect(math.floor(x), math.floor(y), math.max(math.ceil(w), 1), math.max(math.ceil(h), 1))
end

local function Poly(points, c)
    surface.SetDrawColor(c[1], c[2], c[3], c[4] or 255)
    draw.NoTexture()
    surface.DrawPoly(points)
end

-- Cores
local US_RED, US_BLUE, WHITE = { 178, 34, 52 }, { 60, 59, 110 }, { 255, 255, 255 }
local BR_GREEN, BR_YELLOW, BR_BLUE = { 0, 156, 59 }, { 255, 223, 0 }, { 0, 39, 118 }

-- Estrela de 5 pontas = 5 "pipas" convexas (surface.DrawPoly só desenha polígonos convexos).
local STAR_INNER = 0.382
local function Star(cx, cy, r, c)
    if r < 3.2 then                                   -- pequena demais: um pontinho
        local d = math.max(2, math.floor(r * 1.7 + 0.5))
        Rect(cx - d / 2, cy - d / 2, d, d, c)
        return
    end
    for k = 0, 4 do
        local a  = math.rad(-90 + 72 * k)
        local al = math.rad(-90 + 72 * k - 36)
        local ar = math.rad(-90 + 72 * k + 36)
        Poly({
            { x = cx, y = cy },
            { x = cx + math.cos(al) * r * STAR_INNER, y = cy + math.sin(al) * r * STAR_INNER },
            { x = cx + math.cos(a) * r, y = cy + math.sin(a) * r },
            { x = cx + math.cos(ar) * r * STAR_INNER, y = cy + math.sin(ar) * r * STAR_INNER },
        }, c)
    end
end

local function FlagUS(x, y, w, h)
    for i = 0, 12 do                                  -- 13 listras
        local y0, y1 = math.floor(y + i * h / 13), math.floor(y + (i + 1) * h / 13)
        Rect(x, y0, w, y1 - y0, (i % 2 == 0) and US_RED or WHITE)
    end
    local cw, ch = math.floor(w * 0.4), math.floor(y + 7 * h / 13) - y
    Rect(x, y, cw, ch, US_BLUE)                       -- quadro azul com 50 estrelas (9 fileiras: 6 e 5 alternadas)
    local r = ch / 10 * 0.42
    for row = 0, 8 do
        local cy = y + ch * (row + 1) / 10
        if row % 2 == 0 then
            for k = 0, 5 do Star(x + cw * (2 * k + 1) / 12, cy, r, WHITE) end
        else
            for k = 0, 4 do Star(x + cw * (2 * k + 2) / 12, cy, r, WHITE) end
        end
    end
end

local function FlagBR(x, y, w, h)
    Rect(x, y, w, h, BR_GREEN)
    local mx, my = x + w / 2, y + h / 2
    local dx, dy = w * (1.7 / 20), h * (1.7 / 14)
    Poly({                                            -- losango amarelo
        { x = x + dx, y = my }, { x = mx, y = y + dy }, { x = x + w - dx, y = my }, { x = mx, y = y + h - dy },
    }, BR_YELLOW)

    local r, n = h * (3.5 / 14), 36
    local disc = {}
    for i = 0, n - 1 do
        local a = 2 * math.pi * i / n
        disc[#disc + 1] = { x = mx + math.cos(a) * r, y = my + math.sin(a) * r }
    end
    Poly(disc, BR_BLUE)                               -- globo azul

    -- faixa branca curva (trechos convexos ao longo de uma curva suave, da esquerda para a direita)
    local function Band(t)
        local ax, ay = mx - r * 0.92, my + r * 0.12
        local bx, by = mx + r * 0.10, my + r * 0.55
        local cx, cy = mx + r * 0.92, my - r * 0.18
        local u = 1 - t
        return u * u * ax + 2 * u * t * bx + t * t * cx, u * u * ay + 2 * u * t * by + t * t * cy
    end
    local th, segs = r * 0.20, 10
    for i = 0, segs - 1 do
        local x0, y0 = Band(i / segs)
        local x1, y1 = Band((i + 1) / segs)
        Poly({
            { x = x0, y = y0 - th }, { x = x1, y = y1 - th }, { x = x1, y = y1 + th }, { x = x0, y = y0 + th },
        }, WHITE)
    end
end

-- id = "us" (Estados Unidos) | "br" (Brasil). (x, y) = canto superior esquerdo.
function RL.DrawFlag(id, x, y, w, h)
    if id == "br" then FlagBR(x, y, w, h) else FlagUS(x, y, w, h) end
    surface.SetDrawColor(0, 0, 0, 120)                 -- contorno fininho
    surface.DrawOutlinedRect(x, y, w, h)
end

-- ------------------------------------------------------------------ botão de idioma (bandeira + nome)
local COL_ACC  = Color(255, 196, 0)
local COL_DARK = Color(30, 34, 44)

local function LangButton(parent, lang, onPick)
    local b = vgui.Create("DButton", parent)
    b:SetText("")
    b.RLLang = lang
    b.DoClick = function()
        if onPick then onPick(lang) end
    end
    b.Paint = function(s, w, h)
        local sel = (RL.CurLang == lang.id)
        local hov = s:IsHovered()
        draw.RoundedBox(8, 0, 0, w, h, sel and COL_ACC or (hov and Color(70, 78, 96) or Color(48, 54, 68)))
        draw.RoundedBox(6, 3, 3, w - 6, h - 6, hov and Color(40, 46, 60) or Color(30, 34, 44))
        local fh = math.floor((h - 6) * 0.62)
        local fw = math.floor(fh * 1.9)
        if fw > w - 24 then fw = w - 24 fh = math.floor(fw / 1.9) end
        RL.DrawFlag(lang.flag, math.floor((w - fw) / 2), 12, fw, fh)
        draw.SimpleText(lang.name, "RL_UI_Head", w / 2, h - math.floor((h - 12 - fh) / 2) - 2,
            sel and COL_ACC or Color(240, 240, 240), TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
    end
    return b
end

-- Linha com os dois botões (usada na aba Opções do menu).
function RL.AddLangRow(parent)
    local row = vgui.Create("DPanel", parent)
    row:Dock(TOP)
    row:SetTall(96)
    row:DockMargin(0, 8, 0, 0)
    row.Paint = function() end
    for _, lang in ipairs(RL.Languages) do
        local b = LangButton(row, lang, function(l) RL.SetLang(l.id, true) end)
        b:Dock(LEFT)
        b:SetWide(200)
        b:DockMargin(0, 0, 10, 0)
    end
    return row
end

-- ------------------------------------------------------------------ tela de escolha (primeira vez no servidor)
function RL.OpenLangPicker()
    if IsValid(RL.LangPicker) then RL.LangPicker:MakePopup() return RL.LangPicker end

    local frame = vgui.Create("DFrame")
    RL.LangPicker = frame
    frame:SetSize(math.min(ScrW() - 40, 540), math.min(ScrH() - 40, 330))
    frame:Center()
    frame:SetTitle("")
    frame:SetDraggable(true)
    frame:ShowCloseButton(true)
    frame:MakePopup()
    frame.Paint = function(s, w, h)
        draw.RoundedBox(10, 0, 0, w, h, Color(24, 28, 36))
        draw.RoundedBoxEx(10, 0, 0, w, 34, COL_ACC, true, true, false, false)
        draw.SimpleText("RACE LEAGUE", "RL_UI_Head", 14, 17, Color(20, 20, 20), TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
        draw.SimpleText("Select your language", "RL_UI_Title", w / 2, 66, Color(240, 240, 240), TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
        draw.SimpleText("Selecione seu idioma", "RL_UI_Head", w / 2, 94, Color(165, 170, 182), TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
        draw.SimpleText("You can change it later: race menu > Options, or the console command  rl_language", "RL_UI_Text",
            w / 2, h - 34, Color(165, 170, 182), TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
        draw.SimpleText("Você pode mudar depois: menu da corrida > Opções, ou o comando  rl_language", "RL_UI_Text",
            w / 2, h - 16, Color(165, 170, 182), TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
    end

    local holder = vgui.Create("DPanel", frame)
    holder:Dock(FILL)
    holder:DockMargin(20, 80, 20, 40)
    holder.Paint = function() end
    local count = #RL.Languages
    for _, lang in ipairs(RL.Languages) do
        local b = LangButton(holder, lang, function(l)
            RL.SetLang(l.id, true)
            if IsValid(frame) then frame:Close() end
        end)
        b:Dock(LEFT)
        b:SetWide(math.floor((frame:GetWide() - 40 - 16 * (count - 1)) / count))
        b:DockMargin(0, 0, 16, 0)
    end
    return frame
end

-- primeira vez: abre a tela de escolha logo depois de entrar no servidor
hook.Add("InitPostEntity", "RL_LangPicker", function()
    timer.Simple(2, function()
        if RL.cvLangSet:GetInt() == 0 then RL.OpenLangPicker() end
    end)
end)

-- trocou o idioma: o menu aberto é refeito no idioma novo (na aba Opções, onde o jogador estava)
hook.Add("RL_LanguageChanged", "RL_LangRebuildMenu", function()
    if IsValid(RL.Menu) then
        RL.Menu:Remove()
        timer.Remove("RL_MenuTick")
        RL.OpenMenu(true)
    end
end)

concommand.Add("rl_language", function(_, _, args)
    local want = string.lower(tostring(args and args[1] or ""))
    if want == "" then RL.OpenLangPicker() return end
    if not RL.SetLang(want, true) then
        local ids = {}
        for _, l in ipairs(RL.Languages) do ids[#ids + 1] = l.id end
        print("[Race League] rl_language <" .. table.concat(ids, "|") .. ">")
    end
end)
