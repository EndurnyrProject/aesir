defmodule Aesir.ZoneServer.Mmo.Skills.Alchemist.AmBerserkpitcher do
  @moduledoc """
  Aid Berserk Potion (AM_BERSERKPITCHER).

  A player throws a Berserk Potion at whoever Potion Pitcher reaches, for 2
  potions and 10 SP plus 8% of its current SP. A spirit skill: an Alchemist
  holds it while under a soul link.

  The throw is Potion Pitcher's. The potion restores nothing: its script speeds
  the recipient's attacks up, and thrown it lasts half as long as drunk. A
  player recipient, the thrower included, must have the level the potion asks
  for, or the throw fails with the SP spent and the potions kept; a Homunculus
  or a monster needs none.

  Renewal: a 1 s fixed cast. Pre-renewal: instant, with a 0.5 s delay. A
  monster would throw Potion Pitcher's table amount, but none casts it.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 446,
    name: :am_berserkpitcher,
    requires: [],
    display_name: "Aid Berserk Potion",
    max_level: 1,
    target_type: :target_ally,
    damage_type: :no_damage,
    damage_kind: :none,
    range: 9,
    quest_skill: true,
    quest_owner_job: :alchemist,
    spirit_skill: true,
    sp_cost: [10],
    item_cost: [%{id: 657, amount: 2}],
    fixed_cast_time: [renewal: [1_000], pre_renewal: []],
    after_cast_delay: [renewal: [], pre_renewal: [500]]

  alias Aesir.ZoneServer.Mmo.Combat.PotionRecovery
  alias Aesir.ZoneServer.Mmo.ItemManagement.Items
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Cost
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skills.Alchemist.AmPotionpitcher
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @berserk_potion 657
  @current_sp_percent 8

  @impl Active
  defdelegate skilluse_check(caster, target, level, definition), to: AmPotionpitcher

  @impl Active
  defdelegate validate(caster, target, level, definition), to: AmPotionpitcher

  @doc "The flat SP plus 8% of the SP the caster has at that moment."
  @impl Active
  @spec dynamic_cost(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) :: Cost.t()
  def dynamic_cost(%PlayerState{stats: stats} = caster, _target, level, definition) do
    base =
      Definition.requirement_at_level(definition.sp_cost, level) +
        div(stats.current_state.sp * @current_sp_percent, 100)

    Cost.from_definition(caster, definition, level,
      sp: Cost.resolve_sp(caster, definition, level, base)
    )
  end

  @impl Active
  @spec cast(PlayerState.t() | MobState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:deferred, PlayerState.t(), AmPotionpitcher.delivery()}
          | {:failed, PlayerState.t(), :skill_failed, :spare_items}
          | {:skipped, PlayerState.t(), :target_dead}
          | {:ok, MobState.t()}
          | {:error, atom()}
  def cast(%PlayerState{} = caster, target, _level, definition) do
    with {:ok, unit} <- AmPotionpitcher.living_target(caster, target),
         :ok <- check_level(unit),
         recipient = PotionRecovery.recipient(unit, definition.id),
         {:ok, thrower, delivery} <-
           AmPotionpitcher.throw_potion(caster, recipient, @berserk_potion, definition) do
      {:deferred, thrower, delivery}
    else
      :recipient_dead -> {:skipped, caster, :target_dead}
      :level_too_low -> {:failed, caster, :skill_failed, :spare_items}
      {:error, _reason} = error -> error
    end
  end

  def cast(%MobState{} = caster, target, level, definition),
    do: AmPotionpitcher.cast(caster, target, level, definition)

  @doc "A throw at a skill unit shows itself and spends the potions, with nothing to restore."
  @impl Active
  def cast_at_skill_unit(%PlayerState{} = caster, target, level, definition),
    do: AmPotionpitcher.throw_at_skill_unit(caster, target, level, @berserk_potion, definition)

  def cast_at_skill_unit(caster, target, level, definition),
    do: AmPotionpitcher.cast_at_skill_unit(caster, target, level, definition)

  defp check_level(%PlayerState{stats: %{progression: %{base_level: level}}}) do
    {:ok, %{equip_level_min: required}} = Items.by_id(@berserk_potion)
    if level < required, do: :level_too_low, else: :ok
  end

  defp check_level(_unit), do: :ok
end
