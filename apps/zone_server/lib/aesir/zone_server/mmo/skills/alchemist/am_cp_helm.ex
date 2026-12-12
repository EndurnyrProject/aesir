defmodule Aesir.ZoneServer.Mmo.Skills.Alchemist.AmCpHelm do
  @moduledoc """
  Chemical Protection Helm (AM_CP_HELM).

  Both modes coat the piece for 2 minutes per level with a Coating Bottle.
  Renewal: a 2 s fixed cast and a 0.5 s delay. Pre-renewal: a 2 s cast.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 237,
    name: :am_cp_helm,
    status: :sc_cp_helm,
    display_name: "Chemical Protection Helm",
    max_level: 5,
    target_type: :target_ally,
    shows_own_effect: true,
    range: 1,
    sp_cost: [renewal: List.duplicate(20, 5), pre_renewal: List.duplicate(25, 5)],
    item_cost: [%{id: 7139, amount: 1}],
    duration: [120_000, 240_000, 360_000, 480_000, 600_000],
    cast_time: [renewal: [], pre_renewal: List.duplicate(2_000, 5)],
    fixed_cast_time: [renewal: List.duplicate(2_000, 5), pre_renewal: []],
    after_cast_delay: [renewal: List.duplicate(500, 5), pre_renewal: []]

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skills.Alchemist.ChemicalProtection
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @impl Active
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()}
          | {:failed, PlayerState.t(), atom(), :spare_items}
  def cast(caster, target, level, definition),
    do: ChemicalProtection.cast(caster, target, level, definition, :sc_cp_helm, :head_top)

  @impl Active
  def cast_at_skill_unit(caster, _level, _definition),
    do: ChemicalProtection.cast_at_skill_unit(caster)
end
