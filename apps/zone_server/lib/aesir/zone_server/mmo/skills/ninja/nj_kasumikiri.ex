defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjKasumikiri do
  @moduledoc """
  Vanishing Slash strikes one adjacent enemy with a weapon hit and, when the
  hit lands for at least one damage and the target survives it, hides the
  caster for 30 seconds per level (Hiding level = skill level, which ends a
  held Close Confine). A miss, a hit that deals nothing or a kill still pays
  the SP and gives no Hiding. It cannot be used while hidden.

  Renewal strikes for `100 + 20 * level` percent split over two hits, for 8 SP
  and a 0.5 s cooldown. Pre-renewal strikes for `100 + 10 * level` percent in
  one hit, for `8 + 2 * level` SP and a 1 s after-cast delay.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 528,
    name: :nj_kasumikiri,
    shows_own_effect: true,
    display_name: "Vanishing Slash",
    max_level: 10,
    requires: [],
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :weapon,
    range: 1,
    element: :weapon,
    hit_count: [renewal: -2, pre_renewal: 1],
    sp_cost: [renewal: List.duplicate(8, 10), pre_renewal: Enum.to_list(10..28//2)],
    after_cast_delay: [renewal: [], pre_renewal: List.duplicate(1_000, 10)],
    cooldown: [renewal: List.duplicate(500, 10), pre_renewal: []]

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Caster
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter

  @behaviour Active

  @impl Active
  def cast(caster, {:unit, target}, level, definition) do
    notice = %{level: level, map_name: caster.map_name, deferred_epoch: caster.deferred_epoch}

    with :ok <-
           Combat.execute_skill_attack(caster, target,
             skill_id: definition.id,
             skill_level: level,
             skill_ratio: 100 + ratio_per_level(GameMode.mode()) * level,
             hit_divisions: Definition.hit_count_at_level(definition, level),
             skip_range: true,
             skip_crit: true,
             notify_on_survive: {self(), __MODULE__, notice}
           ),
         do: {:ok, caster}
  end

  @doc """
  Hides the caster at `level` for `30_000 * level` ms when the target's
  survival notice of a connected Vanishing Slash reaches the caster's session.
  A caster that died, warped or teleported since the cast drops the notice.
  """
  @impl Active
  def deferred(
        %{level: level, map_name: map_name, deferred_epoch: epoch},
        %{map_name: map_name, deferred_epoch: epoch} = caster
      ) do
    adapter = Caster.for(caster)
    id = adapter.id(caster)

    _ =
      StatusInterpreter.apply_status(adapter.unit_type(caster), id, :sc_hiding,
        duration: 30_000 * level,
        val1: level,
        caster_id: id
      )

    :ok
  end

  def deferred(_notice, _caster), do: :ok

  defp ratio_per_level(:renewal), do: 20
  defp ratio_per_level(:pre_renewal), do: 10
end
