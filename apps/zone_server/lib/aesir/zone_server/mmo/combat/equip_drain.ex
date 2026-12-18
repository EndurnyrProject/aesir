defmodule Aesir.ZoneServer.Mmo.Combat.EquipDrain do
  @moduledoc """
  Equipment drain for one logical hit. Both hands roll independently against
  the primary damage, even on skills with no off-hand hit. The attacker's
  gain is settled during the cast, not when delayed damage lands.
  """

  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.EquipmentBonuses
  alias Aesir.ZoneServer.Mmo.Combat.HpDrain
  alias Aesir.ZoneServer.Mmo.Combat.SpDrain
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.ScriptVitals

  @type gain :: {integer(), integer()}
  @ranger_traps [2239, 2253, 2254]

  @doc "Weapon hits, including mixed hits, and Cluster Bomb, Firing Trap and Icebound Trap drain."
  @spec eligible?(map()) :: boolean()
  def eligible?(%{hit_info: %{dmg_type: :physical}}), do: true
  def eligible?(%{hit_info: %{weapon_flag?: true}}), do: true
  def eligible?(%{hit_info: %{dmg_type: :misc}, skill_id: id}), do: id in @ranger_traps
  def eligible?(_hit), do: false

  @doc "The attacker's signed HP and SP gains, not damage to the defender."
  @spec roll(Combatant.t(), Combatant.t(), integer()) :: gain()
  def roll(
        %Combatant{unit_type: :player, unit_id: id},
        %Combatant{unit_type: :player, unit_id: id},
        _damage
      ),
      do: {0, 0}

  def roll(%Combatant{unit_type: :player} = attacker, %Combatant{} = target, damage)
      when damage > 0 do
    attacker = class_bonuses(attacker, target.class)
    mods = attacker.equip_modifiers
    hp = HpDrain.roll(attacker, damage)
    sp = SpDrain.roll(attacker, damage)

    left_hp =
      EquipmentBonuses.roll_drain(
        damage,
        Map.get(mods, :left_hp_drain_rate, 0),
        Map.get(mods, :left_hp_drain_percent, 0)
      )

    left_sp =
      EquipmentBonuses.roll_drain(
        damage,
        Map.get(mods, :left_sp_drain_rate, 0),
        Map.get(mods, :left_sp_drain_percent, 0)
      )

    {hp + left_hp + Map.get(mods, :hp_drain_value, 0) + Map.get(mods, :left_hp_drain_value, 0) +
       EquipmentBonuses.hp_drain_value(attacker, target),
     sp + left_sp + Map.get(mods, :left_sp_drain_value, 0) + SpDrain.race_value(attacker, target) +
       EquipmentBonuses.sp_drain_class_value(attacker, target)}
  end

  def roll(%Combatant{}, %Combatant{}, _damage), do: {0, 0}

  # Unqualified flat bonuses apply only to normal and boss targets.
  defp class_bonuses(attacker, class) when class in [:normal, :boss], do: attacker

  defp class_bonuses(attacker, _class) do
    flat = [:hp_drain_value, :sp_drain_value, :left_hp_drain_value, :left_sp_drain_value]
    %{attacker | equip_modifiers: Map.drop(attacker.equip_modifiers, flat)}
  end

  @doc "Roll once at launch. Outside a local cast, route the gain to the attacker's session."
  @spec on_hit(Combatant.t(), Combatant.t(), integer()) :: :ok
  def on_hit(attacker, target, damage) do
    case roll(attacker, target, damage) do
      {0, 0} -> :ok
      gain -> credit(attacker.unit_id, gain)
    end
  end

  @doc "Collect the caster's gains in hit order, isolating nested casts."
  @spec collect(struct(), (-> result)) :: {result, [gain()]} when result: term()
  def collect(%PlayerState{character_id: id}, fun) do
    key = {__MODULE__, id}
    previous = Process.put(key, [])

    try do
      result = fun.()
      {result, Enum.reverse(Process.get(key))}
    after
      if previous == nil, do: Process.delete(key), else: Process.put(key, previous)
    end
  end

  def collect(_caster, fun), do: {fun.(), []}

  @doc "Apply each gain to the caster's vitals before subsequent cast effects."
  @spec settle(caster, [gain()]) :: caster when caster: struct()
  def settle(caster, []), do: caster

  def settle(%PlayerState{} = caster, gains) do
    Enum.reduce(gains, caster, fn {hp, sp}, current ->
      case ScriptVitals.apply({:heal, hp, sp}, current) do
        {updated, nil} ->
          updated

        {updated, damage} ->
          %{updated | pending_drain_damages: [damage | updated.pending_drain_damages]}
      end
    end)
  end

  defp credit(id, gain) do
    key = {__MODULE__, id}

    case Process.get(key) do
      nil -> dispatch(id, gain)
      gains -> Process.put(key, [gain | gains])
    end

    :ok
  end

  defp dispatch(id, {hp, sp}) do
    if hp != 0, do: DamageApplication.apply_heal(:player, id, {:passive, hp}, id)
    if sp != 0, do: DamageApplication.apply_sp_heal(:player, id, sp)
  end
end
