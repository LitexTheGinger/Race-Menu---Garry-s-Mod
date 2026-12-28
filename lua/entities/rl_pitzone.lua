AddCSLuaFile()

ENT.Type      = "anim"
ENT.Base      = "base_anim"
ENT.PrintName = "Race League - Pit Zone"
ENT.Author    = "Race League"
ENT.Spawnable = false   -- criada com a Ferramenta de Checkpoint (aba Pit do menu)

-- Uma zona de pit pode ser de 3 tipos (veja RL.PitKind):
--   ENTRY / EXIT : portal (como o checkpoint) que marca o início / o fim do pitlane.
--                  O ponto da entidade é o CENTRO do portal, Forward = sentido do pitlane, Right = largura, Up = altura.
--   ROW          : a fileira de pit. O ponto da entidade é o MEIO DA BORDA INICIAL da fileira, NO NÍVEL DO CHÃO;
--                  Forward = sentido em que as vagas se alinham (vaga 1 primeiro). O tamanho das vagas vem das convars
--                  rl_pit_slot_* (RL.PitSlotSizes), então a fileira cresce sozinha: comprimento = Slots x (vaga + folga).
--                  Slots = quantas vagas existem agora (o servidor atualiza conforme os pilotos inscritos).
--                  GateHeight = altura de detecção.
-- Os nomes GateWidth/GateHeight são os mesmos do rl_checkpoint, para o mesmo cálculo de cruzamento servir aos dois.
function ENT:SetupDataTables()
    self:NetworkVar("Int",    0, "Kind")
    self:NetworkVar("Int",    1, "Slots")         -- ROW: número de vagas
    self:NetworkVar("Float",  0, "GateWidth")
    self:NetworkVar("Float",  1, "GateHeight")
end

if SERVER then
    function ENT:Initialize()
        self:SetModel("models/props_junk/PopCan01a.mdl")
        self:SetSolid(SOLID_NONE)          -- não colide com nada: carros atravessam
        self:SetMoveType(MOVETYPE_NONE)
        self:DrawShadow(false)

        if self:GetKind() < 1 then self:SetKind(1) end
        if self:GetGateWidth() <= 0 then self:SetGateWidth(700) end
        if self:GetGateHeight() <= 0 then self:SetGateHeight(400) end
    end

    -- todos os clientes precisam conhecer a zona (HUD, desenho no mundo), mesmo longe
    function ENT:UpdateTransmitState()
        return TRANSMIT_ALWAYS
    end
else
    function ENT:Initialize()
        self:SetRenderBounds(Vector(-50, -50, -50), Vector(50, 50, 50))
    end

    -- o desenho é feito em cl_pit.lua (PostDrawTranslucentRenderables)
    function ENT:Draw() end
end
