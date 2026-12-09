defmodule Aesir.ZoneServer.Mmo.Combat.SkillHeal do
  @moduledoc """
  What a healing skill restores, or deals when it strikes, from its caster to a
  target: the skill's base amount, the caster's heal bonuses, the target's
  received-heal bonuses and penalties and, in renewal, the caster's MATK part.
  Everything the target's bonuses add is decided here; the target's session
  only takes the amount.

  Base amounts. A skill implementing `heal_base/2` (Sanctuary, pre-renewal Apple
  of Idun) heals its own base, with no level cap, Meditatio or Brain Surgery.
  Every other healing skill takes the Heal base: at level 11 and above always
  9999, with no other step. Otherwise pre-renewal `(base level + INT) / 8 * (4 +
  8 * level)`, renewal `(base level + INT) / 5 * 30 * level / 10`, raised 2% per
  Meditatio level of a player caster, or else 2% per Brain Surgery level of a
  Homunculus caster, and doubled when a female Super Novice heals her spouse.
  INT is the caster's effective stat.

  A strike (`heal?` false), or anything on a mercenary, halves the base unless
  the skill sets `unhalved_heal_strike`.

  Bonuses. A player caster's heal power (`bHealPower`, never for a skill setting
  `ignore_heal_power`) and the skill's own heal bonus (`bSkillHeal`); a player
  target's received heal power (`bHealPower2`) and the skill's received bonus
  (`bSkillHeal2`); the target's Increase Heal Rate and, in renewal, 2% per
  Assumptio level, neither for a skill setting `ignore_target_heal_rate`.
  Pre-renewal applies the caster's bonus, then the target's received bonus, then
  Increase Heal Rate, each as its own truncating percentage. Renewal sums them
  all (Meditatio and Brain Surgery included) into one percentage of the base,
  then adds the MATK part (none for a skill setting `no_heal_matk`): a roll over
  the caster's base MATK bounds without item or skill MATK.

  Penalties, on a heal only: Critical Wound subtracts its percentage from the
  amount in pre-renewal, while renewal multiplies by a binary32-rounded remaining
  share before H.Plus. No Recovery replaces that penalty with 100%. Renewal
  then raises a player caster's heal by H.Plus and never heals below 1.
  """

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat.DamageShared
  alias Aesir.ZoneServer.Mmo.Homunculus.Stats, as: HomunculusStats
  alias Aesir.ZoneServer.Mmo.JobManagement.JobLineage
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Learned
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @meditatio 363

  @max_heal_level 11
  @max_heal 9_999

  @typedoc """
  What the recipe reads from the caster, taken from its live state by `caster/1`.
  `learned` holds every skill at the player's current level, learned or granted.
  `spouse` is the partner a female Super Novice's Heal doubles on.
  """
  @type caster :: %{
          required(:player?) => boolean(),
          required(:base_level) => non_neg_integer(),
          required(:int) => non_neg_integer(),
          required(:vit) => non_neg_integer(),
          required(:learned) => map(),
          required(:brain_rate) => non_neg_integer(),
          required(:equipment) => map(),
          required(:heal_matk_min) => non_neg_integer(),
          required(:heal_matk_max) => non_neg_integer(),
          required(:hplus) => integer(),
          optional(:spouse) => pos_integer() | nil
        }

  @doc """
  The base a healing skill heals at `level` instead of the Heal base, or `nil`
  for the Heal base. Optional: a skill without it takes the Heal base.
  """
  @callback heal_base(caster(), pos_integer()) :: non_neg_integer() | nil

  @doc "Reads the recipe's caster inputs from a live caster state."
  @spec caster(struct()) :: caster()
  def caster(%PlayerState{stats: stats} = player) do
    %{
      player?: true,
      base_level: stats.progression.base_level,
      int: Stats.get_effective_stat(stats, :int),
      vit: Stats.get_effective_stat(stats, :vit),
      learned: Stats.effective_skills(stats),
      brain_rate: 0,
      equipment: stats.modifiers.equipment,
      heal_matk_min: stats.combat_stats.heal_matk_min,
      heal_matk_max: stats.combat_stats.heal_matk_max,
      hplus: Map.get(stats.combat_stats, :hplus, 0),
      spouse: spouse(player)
    }
  end

  def caster(%HomunculusState{} = homunculus) do
    %{
      player?: false,
      base_level: homunculus.level,
      int: homunculus.int,
      vit: homunculus.vit,
      learned: %{},
      brain_rate: HomunculusStats.healing_touch_bonus_rate(homunculus),
      equipment: %{},
      heal_matk_min: homunculus.combat_stats.matk_min,
      heal_matk_max: homunculus.combat_stats.matk_max,
      hplus: 0
    }
  end

  def caster(%module{} = state) do
    combatant = module.to_combatant(state)
    combat_stats = combatant.combat_stats

    %{
      player?: false,
      base_level: combatant.progression.base_level,
      int: combatant.base_stats.int,
      vit: combatant.base_stats.vit,
      learned: %{},
      brain_rate: 0,
      equipment: %{},
      heal_matk_min: Map.fetch!(combat_stats, :heal_matk_min),
      heal_matk_max: Map.fetch!(combat_stats, :heal_matk_max),
      hplus: 0
    }
  end

  @doc """
  The amount `skill_id` at `level` heals `target` (`heal?` true) or deals to it
  (`heal?` false). `target` is the recipient's `{unit_type, unit_id}`, or `nil`
  when it is not a unit, which takes no target bonus or penalty.
  """
  @spec amount(caster(), Ref.t() | nil, pos_integer(), pos_integer(), boolean()) :: integer()
  def amount(caster, target, skill_id, level, heal?) do
    mode = GameMode.mode()

    case own_base(skill_id, caster, level) do
      nil when level >= @max_heal_level ->
        @max_heal

      nil ->
        {hp, rate} = heal_base(mode, caster, target, level)
        recipe(mode, caster, target, skill_id, hp, rate, heal?)

      hp ->
        recipe(mode, caster, target, skill_id, hp, 0, heal?)
    end
  end

  defp own_base(skill_id, caster, level) do
    with {:ok, %{name: name}} <- Catalog.by_id(skill_id),
         {:ok, module} <- Catalog.module_for(name),
         true <- function_exported?(module, :heal_base, 2) do
      module.heal_base(caster, level)
    else
      _no_own_base -> nil
    end
  end

  # The Heal base and the caster's pooled renewal rate; classic applies
  # Meditatio or Brain Surgery to the base at once.
  defp heal_base(:pre_renewal, caster, target, level) do
    hp = div(caster.base_level + caster.int, 8) * (4 + level * 8)
    {hp |> percent(caster_skill_rate(caster)) |> spouse_bonus(caster, target), 0}
  end

  defp heal_base(:renewal, caster, target, level) do
    hp = div(div(caster.base_level + caster.int, 5) * 30 * level, 10)
    {spouse_bonus(hp, caster, target), caster_skill_rate(caster)}
  end

  defp spouse(%PlayerState{sex: "F", partner_id: partner_id, stats: stats})
       when partner_id > 0 do
    if JobLineage.super_novice_classed?(stats.progression.job_id), do: partner_id
  end

  defp spouse(_player), do: nil

  defp spouse_bonus(hp, %{spouse: partner_id}, {:player, partner_id}), do: hp * 2
  defp spouse_bonus(hp, _caster, _target), do: hp

  # Meditatio for a player caster, else Brain Surgery for a Homunculus caster.
  defp caster_skill_rate(%{player?: true, learned: learned}),
    do: 2 * Learned.learned_level(learned, @meditatio)

  defp caster_skill_rate(%{brain_rate: rate}), do: rate

  defp recipe(:pre_renewal, caster, target, skill_id, hp, _rate, heal?) do
    hp
    |> halve(heal?, target, skill_id)
    |> percent(caster_heal_power(caster, skill_id))
    |> percent(received_heal_power(target, skill_id))
    |> percent(target_heal_rate(target, skill_id))
    |> healing_penalty(heal?, target, :pre_renewal)
  end

  defp recipe(:renewal, caster, target, skill_id, hp, skill_rate, heal?) do
    bonus =
      skill_rate + caster_heal_power(caster, skill_id) + received_heal_power(target, skill_id) +
        target_heal_rate(target, skill_id)

    hp =
      hp
      |> halve(heal?, target, skill_id)
      |> percent(bonus)
      |> Kernel.+(matk_part(caster, skill_id))
      |> healing_penalty(heal?, target, :renewal)
      |> percent(if caster.player? and caster.hplus > 0, do: caster.hplus, else: 0)

    if heal?, do: max(hp, 1), else: hp
  end

  defp percent(hp, 0), do: hp
  defp percent(hp, rate), do: hp + div(hp * rate, 100)

  defp halve(hp, heal?, target, skill_id) do
    if (not heal? or match?({:mercenary, _id}, target)) and
         not Catalog.flag?(skill_id, :unhalved_heal_strike),
       do: div(hp, 2),
       else: hp
  end

  defp caster_heal_power(%{player?: true, equipment: equipment}, skill_id) do
    power =
      if Catalog.flag?(skill_id, :ignore_heal_power),
        do: 0,
        else: Map.get(equipment, :heal_power, 0)

    power + Map.get(equipment, {:skill_heal, skill_id}, 0)
  end

  defp caster_heal_power(_caster, _skill_id), do: 0

  defp received_heal_power({:player, id}, skill_id) do
    case UnitRegistry.get_unit(:player, id) do
      {:ok, {_module, %PlayerState{stats: %{modifiers: %{equipment: equipment}}}, _pid}} ->
        Map.get(equipment, :heal_power2, 0) + Map.get(equipment, {:skill_heal2, skill_id}, 0)

      _unavailable ->
        0
    end
  end

  defp received_heal_power(_target, _skill_id), do: 0

  # What the target's statuses add to a healing skill (Increase Heal Rate,
  # renewal Assumptio), unless the skill ignores them.
  defp target_heal_rate(nil, _skill_id), do: 0

  defp target_heal_rate({type, id}, skill_id) do
    if Catalog.flag?(skill_id, :ignore_target_heal_rate),
      do: 0,
      else: StatusInterpreter.received_heal_bonus(type, id, :skill)
  end

  defp matk_part(caster, skill_id) do
    if Catalog.flag?(skill_id, :no_heal_matk),
      do: 0,
      else: DamageShared.roll(caster.heal_matk_min, caster.heal_matk_max)
  end

  defp healing_penalty(hp, true, {type, id}, mode),
    do: reduce_heal(hp, StatusInterpreter.heal_penalty(type, id), mode)

  defp healing_penalty(hp, _heal?, _target, _mode), do: hp

  defp reduce_heal(hp, penalty, _mode) when penalty <= 0, do: hp

  defp reduce_heal(hp, penalty, :pre_renewal), do: hp - div(hp * penalty, 100)

  defp reduce_heal(hp, penalty, :renewal) do
    <<remaining::float-32>> = <<(100 - min(penalty, 100)) / 100::float-32>>
    trunc(hp * remaining)
  end
end
