defmodule Aesir.ZoneServer.Mmo.Skills.Blacksmith.BsAdrenaline do
  @moduledoc """
  Adrenaline Rush (BS_ADRENALINE). Shares an attack-speed buff with the caster and
  every same-map party member wielding an axe or mace within the default 14-cell
  area, for 30 s per level and 20 to 32 SP; a Hilt Binding caster adds 10% duration.
  Non-player self-casts apply the full buff without a weapon or party check.

  Renewal: a flat +7 attack speed plus 5 plus 3 per level HIT for everyone.
  Pre-renewal: a 30 percent attack speed rate for the caster and 20 percent for
  recipients (the status reads who cast it), with no HIT.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 111,
    name: :bs_adrenaline,
    requires: [],
    display_name: "Adrenaline Rush",
    max_level: 5,
    target_type: :self,
    damage_type: :no_damage,
    effect_source: :target,
    splash_radius: 14,
    sp_cost: [20, 23, 26, 29, 32],
    duration: [30_000, 60_000, 90_000, 120_000, 150_000],
    status: :sc_adrenaline,
    require_weapon: [:one_handed_axe, :two_handed_axe, :mace],
    damage_splash: true

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.CastConditions
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.PartyBuff
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @impl Active
  def cast(%PlayerState{character_id: caster_id} = caster, :self, level, definition) do
    params = [
      val1: level,
      caster_id: caster_id,
      duration: Definition.table_at_level(definition.duration, level),
      own: [val2: 1]
    ]

    with :ok <-
           PartyBuff.apply(caster, definition, level, params, fn member ->
             PartyBuff.wields_any?(member, definition.require_weapon)
           end) do
      {:ok, caster}
    end
  end

  def cast(caster, target, level, definition) do
    {source_type, caster_id} = source = CastConditions.caster_ref(caster)
    {type, id} = recipient = Active.target_unit_ref(caster, target)

    outcome =
      StatusInterpreter.apply_status(type, id, :sc_adrenaline,
        caster_id: caster_id,
        source_type: source_type,
        val1: level,
        val2: if(source == recipient, do: 1, else: 0),
        duration: Definition.table_at_level(definition.duration, level)
      )

    unless outcome == {:error, :wrong_weapon},
      do: Effect.show(caster, {:unit, recipient}, level, definition, outcome)

    {:ok, caster}
  end
end
