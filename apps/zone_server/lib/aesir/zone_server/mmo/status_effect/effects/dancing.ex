defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Dancing do
  @moduledoc """
  Performing lock for pre-renewal fields and renewal Moonlit Water Mill.

  The performer cannot attack and may use only the listed skills unless Longing
  relaxes an ensemble lock; a renewal performer starts no skill but from an
  item, while a listed skill it already began still completes. Ending the lock
  ends its field, then Longing in
  pre-renewal or Ensemble Fatigue in renewal. The state carries
  `upkeep` in seconds and `upkeep_sp` (default one), tripled under Longing.
  Every `upkeep` seconds a player pays it or stops performing, and stops too
  once the payment leaves no SP. A monster performer pays nothing but stops on
  that same beat if it has no SP.

  `root` is `:none` for mobile solo songs, `:ensemble` for ensembles freed by
  Longing, or `:always` for Moonlit and Hermode. Older entries infer the root
  from a positive partner character id in `val4`. A player walking without
  Longing (pre-renewal) or Ensemble Fatigue (renewal) is slowed by
  `500 - 40 * Lesson` percent, or `500 - 50 * Lesson` under the Bard and Dancer
  link, reading the performer's current sex-specific Lesson level; a monster is
  not slowed.
  """

  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_dancing,
    flags: [renewal: [], pre_renewal: [:stop_attacking]],
    no_dispel: true,
    no_clear_buff: true,
    overlap_ignore_level: true,
    no_save: true,
    bypass_resistance: true,
    remove_on_map_change: true,
    end_on_end: [renewal: [:sc_ensemblefatigue], pre_renewal: [:sc_longing]],
    target_types: [:player, :mob],
    properties: [:prevents_attack, :prevents_skills],
    allow_skills: [316, 324, 304, 487],
    tick_interval: 1_000,
    icon: :bdplaying

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusEffect.Definition
  alias Aesir.ZoneServer.Mmo.StatusEffect.Upkeep
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Stats, as: PlayerStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @impl true
  @spec modifiers(StatusEntry.t(), Definition.context()) :: map()
  def modifiers(_entry, context) do
    unit_type = Map.get(context, :unit_type)
    id = Map.get(context, :target_id)

    slow =
      if unit_type == :mob or slow_lifted?(unit_type, id),
        do: 0,
        else: 500 - lesson_relief({unit_type, id}) * lesson(id)

    %{no_natural_sp_regen: true, movement_speed: slow}
  end

  @impl true
  @spec on_tick(Definition.target(), StatusEntry.t(), Definition.context()) ::
          {:ok, StatusEntry.t()} | :remove
  def on_tick(
        {type, id},
        %StatusEntry{state: %{upkeep: upkeep, ticks: ticks}} = entry,
        _context
      ) do
    updated = %{entry | state: %{entry.state | ticks: ticks + 1}}

    if rem(ticks + 1, upkeep) == 0 do
      case pay_upkeep(type, id, entry) do
        :ok -> {:ok, updated}
        :remove -> :remove
      end
    else
      {:ok, updated}
    end
  end

  defp pay_upkeep(:player, id, entry) do
    amount = Map.get(entry.state, :upkeep_sp, 1) * if(longing?(:player, id), do: 3, else: 1)

    case Upkeep.charge({:player, id}, entry, amount) do
      :ok -> :ok
      {:error, :not_found} -> :remove
    end
  end

  defp pay_upkeep(type, id, _entry) do
    case UnitRegistry.get_unit(type, id) do
      {:ok, {_module, %MobState{sp: sp}, _pid}} when sp > 0 -> :ok
      _no_sp -> :remove
    end
  end

  @doc "A paid upkeep that leaves the player performer no SP stops the performance."
  @impl true
  def after_upkeep(_target, _entry, 0), do: :remove
  def after_upkeep(_target, _entry, _sp_left), do: :ok

  @impl true
  @spec after_damage_taken(Definition.target(), StatusEntry.t(), map(), Definition.context()) ::
          :ok | :remove
  def after_damage_taken(_target, _entry, %{damage: damage}, %{target: %{max_hp: max_hp}})
      when is_integer(max_hp) and max_hp > 0 do
    if damage > div(max_hp, 4), do: :remove, else: :ok
  end

  def after_damage_taken(_target, _entry, _hit, _context), do: :ok

  @impl true
  @spec on_expire(Definition.target(), StatusEntry.t(), Definition.context()) :: :ok
  def on_expire(_target, %StatusEntry{val2: group_id}, _context) when is_integer(group_id),
    do: Unit.destroy_async(group_id)

  def on_expire(_target, _entry, _context), do: :ok

  defp lesson(id) do
    case UnitRegistry.get_unit(:player, id) do
      {:ok, {_module, %{sex: sex, stats: stats}, _pid}} when is_map(stats) ->
        PlayerStats.skill_level(stats, if(sex == "M", do: 315, else: 323))

      _unavailable ->
        0
    end
  end

  defp lesson_relief(performer),
    do: if(SoulLink.held?(performer, :bard_dancer), do: 50, else: 40)

  defp longing?(type, id), do: StatusStorage.has_status?(type, id, :sc_longing)

  # The performing slow gives way to Longing in pre-renewal and to Ensemble
  # Fatigue in renewal.
  defp slow_lifted?(type, id) do
    case GameMode.mode() do
      :pre_renewal -> longing?(type, id)
      :renewal -> StatusStorage.has_status?(type, id, :sc_ensemblefatigue)
    end
  end
end
