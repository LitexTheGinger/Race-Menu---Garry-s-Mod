AddCSLuaFile()

ENT.Type      = "anim"
ENT.Base      = "base_anim"
ENT.PrintName = "Race League - Checkpoint"
ENT.Author    = "Race League"
ENT.Spawnable = false   -- criado com o comando rl_cp (veja o README)

-- O checkpoint é um "portal" retangular: o ponto da entidade é o CENTRO do portal,
-- o Forward dela é o sentido correto da corrida, Right = largura, Up = altura.
function ENT:SetupDataTables()
    self:NetworkVar("Int",   0, "Index")        -- 1 = largada/chegada, 2..4 = intermediários
    self:NetworkVar("Float", 0, "GateWidth")
    self:NetworkVar("Float", 1, "GateHeight")
end

if SERVER then
    function ENT:Initialize()
        self:SetModel("models/props_junk/PopCan01a.mdl")
        self:SetSolid(SOLID_NONE)          -- não colide com nada: carros atravessam
        self:SetMoveType(MOVETYPE_NONE)
        self:DrawShadow(false)

        if self:GetIndex() < 1 then self:SetIndex(1) end
        if self:GetGateWidth() <= 0 then self:SetGateWidth(700) end
        if self:GetGateHeight() <= 0 then self:SetGateHeight(400) end
    end

    -- todos os clientes precisam conhecer o checkpoint (HUD / marcador), mesmo longe
    function ENT:UpdateTransmitState()
        return TRANSMIT_ALWAYS
    end
else
    function ENT:Initialize()
        self:SetRenderBounds(Vector(-50, -50, -50), Vector(50, 50, 50))
    end

    -- o desenho do portal é feito em cl_race.lua (PostDrawTranslucentRenderables)
    function ENT:Draw() end
end
