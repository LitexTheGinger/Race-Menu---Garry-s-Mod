AddCSLuaFile()

SWEP.Base          = "weapon_base"
SWEP.PrintName     = "Checkpoint Tool"
SWEP.Author        = "Race League"
SWEP.Category      = "Race League"
SWEP.Instructions  = "Left click: point 1, then point 2 (one edge of the track and the other). Right click: cancel."
SWEP.Spawnable     = true
SWEP.AdminOnly     = true

SWEP.UseHands      = true
SWEP.ViewModel     = "models/weapons/c_toolgun.mdl"
SWEP.WorldModel    = "models/weapons/w_toolgun.mdl"
SWEP.ViewModelFOV  = 54
SWEP.HoldType      = "revolver"
SWEP.Slot          = 5
SWEP.SlotPos       = 10
SWEP.DrawAmmo      = false
SWEP.DrawCrosshair = true

SWEP.Primary.ClipSize      = -1
SWEP.Primary.DefaultClip   = -1
SWEP.Primary.Automatic     = false
SWEP.Primary.Ammo          = "none"
SWEP.Secondary.ClipSize    = -1
SWEP.Secondary.DefaultClip = -1
SWEP.Secondary.Automatic   = false
SWEP.Secondary.Ammo        = "none"

function SWEP:SetupDataTables()
    self:NetworkVar("Bool",   0, "HasA")     -- já existe um ponto 1 esperando o ponto 2?
    self:NetworkVar("Vector", 0, "PointA")
    -- O que a ferramenta cria: 0 = checkpoint; 1 = entrada do pitlane; 2 = saída do pitlane; 3 = fileira de pit (RL.PitKind + 0).
    self:NetworkVar("Int",    0, "Mode")
end

function SWEP:Initialize()
    self:SetHoldType(self.HoldType)
end

function SWEP:Deploy()
    self:SendWeaponAnim(ACT_VM_DRAW)
    return true
end

function SWEP:Holster()
    if SERVER then
        self:SetHasA(false)
        self:SetMode(0)          -- ao guardar a ferramenta, ela volta a criar checkpoints (o modo pit é escolhido no menu)
    end
    return true
end

function SWEP:OnRemove()
    if SERVER then self:SetHasA(false) end
end

-- Clique esquerdo: 1º clique = ponto 1; 2º clique = ponto 2 e cria o checkpoint (próximo CP livre).
function SWEP:PrimaryAttack()
    self:SetNextPrimaryFire(CurTime() + 0.25)
    if CLIENT then return end

    local ply = self:GetOwner()
    if not IsValid(ply) then return end
    if not ply:IsAdmin() then
        RL.Notify(ply, RL.M("Somente administradores podem usar esta ferramenta."), 3)
        return
    end
    if RL.Phase == RL.State.COUNTDOWN or RL.Phase == RL.State.RACING then
        RL.Notify(ply, RL.M("Não dá para editar a pista durante a corrida."), 3)
        return
    end

    local tr = RL.ToolTrace(ply)
    if not tr.Hit then
        RL.Notify(ply, RL.M("Mire numa superfície (chão ou parede)."), 3)
        return
    end

    self:SendWeaponAnim(ACT_VM_PRIMARYATTACK)
    ply:SetAnimation(PLAYER_ATTACK1)

    local mode = self:GetMode()

    if not self:GetHasA() then
        if mode == 0 and not RL.FirstFree(RL.CurrentMask()) then
            RL.Notify(ply, RL.M("Já existem %d checkpoints. Apague um no menu (!corrida > Pista).", RL.MaxCP), 3)
            return
        end
        self:SetPointA(tr.HitPos)
        self:SetHasA(true)
        self:EmitSound("buttons/blip1.wav", 60, 110)
        if mode == 3 then
            RL.Notify(ply, RL.M("Começo da fileira definido. Agora clique mais à frente, na direção em que as vagas ficam."), 1)
        elseif mode > 0 then
            RL.Notify(ply, RL.M("Ponto 1 definido. Agora clique no outro lado do pitlane."), 1)
        else
            RL.Notify(ply, RL.M("Ponto 1 definido. Agora clique no outro lado da pista."), 1)
        end
    else
        local done
        if mode == 0 then
            done = RL.CreateCheckpointFromPoints(ply, self:GetPointA(), tr.HitPos)
        else
            done = RL.CreatePitZone(ply, mode, self:GetPointA(), tr.HitPos)
        end
        if done then self:SetHasA(false) end
    end
end

-- Clique direito / recarregar: cancela o ponto 1.
function SWEP:SecondaryAttack()
    self:SetNextSecondaryFire(CurTime() + 0.25)
    if CLIENT then return end
    if self:GetHasA() then
        self:SetHasA(false)
        RL.Notify(self:GetOwner(), RL.M("Ponto 1 cancelado."), 1)
    end
end

function SWEP:Reload()
    if SERVER and self:GetHasA() then
        self:SetHasA(false)
        RL.Notify(self:GetOwner(), RL.M("Ponto 1 cancelado."), 1)
    end
end

if CLIENT then
    -- instruções na tela enquanto a ferramenta está na mão
    function SWEP:DrawHUD()
        local c = RL.Client or {}
        local sw, sh = ScrW(), ScrH()
        local nextIdx = RL.FirstFree(c.cpMask or 0)
        local mode = self:GetMode()
        local lines
        local L = RL.L

        if c.phase == RL.State.COUNTDOWN or c.phase == RL.State.RACING then
            lines = { L("Corrida em andamento: edição da pista bloqueada.") }
        elseif mode == 3 then
            lines = self:GetHasA() and {
                L("CLIQUE ESQUERDO: definir a direção e criar a FILEIRA DE PIT"),
                L("CLIQUE DIREITO: cancelar o início"),
            } or {
                L("FILEIRA DE PIT  (uma vaga por piloto inscrito)"),
                L("CLIQUE ESQUERDO: início da fileira (meio da borda onde começa a vaga 1)"),
                L("Depois clique mais à frente: a fileira segue nessa direção."),
            }
        elseif mode > 0 then
            local entry = (mode == 1)
            lines = self:GetHasA() and {
                entry and L("CLIQUE ESQUERDO: ponto 2 (o outro lado) e criar a ENTRADA DO PITLANE")
                      or  L("CLIQUE ESQUERDO: ponto 2 (o outro lado) e criar a SAÍDA DO PITLANE"),
                L("CLIQUE DIREITO: cancelar o ponto 1"),
            } or {
                entry and L("ENTRADA DO PITLANE") or L("SAÍDA DO PITLANE"),
                L("CLIQUE ESQUERDO: ponto 1 (uma borda do pitlane)"),
                L("Fique atrás da linha, olhando no sentido do pitlane."),
            }
        elseif not nextIdx then
            lines = { L("Já existem %d checkpoints.", RL.MaxCP), L("Apague um no menu: !corrida > Pista.") }
        elseif not self:GetHasA() then
            lines = {
                (nextIdx == 1) and L("PRÓXIMO: CP%d  (largada / chegada)", nextIdx) or L("PRÓXIMO: CP%d", nextIdx),
                L("CLIQUE ESQUERDO: ponto 1 (uma borda da pista)"),
                L("Fique atrás da linha, olhando no sentido da corrida."),
            }
        else
            lines = {
                L("CLIQUE ESQUERDO: ponto 2 (a outra borda) e criar o CP%d", nextIdx),
                L("CLIQUE DIREITO: cancelar o ponto 1"),
            }
        end

        local y = sh * 0.66
        for i, txt in ipairs(lines) do
            draw.SimpleTextOutlined(txt, i == 1 and "RL_HUD_Mid" or "RL_HUD_Small", sw / 2, y,
                i == 1 and Color(255, 196, 0) or Color(240, 240, 240),
                TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER, 2, Color(0, 0, 0, 220))
            y = y + sh * (i == 1 and 0.04 or 0.03)
        end
    end
end
