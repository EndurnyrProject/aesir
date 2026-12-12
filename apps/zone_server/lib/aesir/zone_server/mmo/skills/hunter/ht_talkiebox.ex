defmodule Aesir.ZoneServer.Mmo.Skills.Hunter.HtTalkiebox do
  @moduledoc """
  Talkie Box (HT_TALKIEBOX), a single-cell trap that speaks its
  caster-supplied text.

  Player casts reuse the latest skill or shop text when no input is supplied;
  mob casts use "Boo!". Not claymore
  spendable and not a harmful trap: the first player or homunculus within one
  cell other than its caster sets it off (monsters never do), friend or foe.

  Going off turns it into a visible used trap for 5 s (never past its own
  lifetime) and makes it due at once, so its interval in the same manager tick,
  right after the used trap is published, broadcasts the stored text as a
  local `ChatLine` spoken by its cell, with no sender name.

  Renewal and pre-renewal agree: a message trap lasting 10 minutes for 1 SP and one trap.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 125,
    name: :ht_talkiebox,
    shows_own_effect: true,
    unit_range: 1,
    is_trap: true,
    display_name: "Talkie Box",
    max_level: 1,
    target_type: :ground,
    damage_type: :no_damage,
    range: 3,
    hit_interval: 1_000,
    unit_duration: [600_000],
    sp_cost: [1],
    item_cost: [%{id: 1065, amount: 1}],
    damage_kind: :misc

  alias Aesir.Net.ChatLine
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Ground
  alias Aesir.ZoneServer.Mmo.Skill.Unit, as: SkillUnit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Cell
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapState
  alias Aesir.ZoneServer.Mmo.Skills.Hunter.Trap
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @behaviour Active
  @behaviour Ground

  @used_duration 5_000

  @impl Active
  @spec cast(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()} | {:error, atom()}
  def cast(caster, target, level, definition),
    do: cast_with_origin(caster, target, level, definition, :direct)

  @impl Active
  @spec cast_with_origin(Active.caster(), Active.target(), pos_integer(), Definition.t(), atom()) ::
          {:ok, Active.caster()} | {:error, atom()}
  def cast_with_origin(%PlayerState{} = caster, {:ground, x, y}, level, definition, origin),
    do: place(caster, {x, y}, level, definition, caster.skill_message, origin)

  def cast_with_origin(%MobState{} = caster, {:ground, x, y}, level, definition, origin),
    do: place(caster, {x, y}, level, definition, "Boo!", origin)

  def cast_with_origin(_caster, _target, _level, _definition, _origin),
    do: {:error, :invalid_target}

  @impl Active
  @spec cast_with_input(
          PlayerState.t(),
          Active.target(),
          pos_integer(),
          Definition.t(),
          binary()
        ) ::
          {:ok, PlayerState.t()} | {:error, atom()}
  def cast_with_input(%PlayerState{} = caster, {:ground, x, y}, level, definition, text),
    do: place(caster, {x, y}, level, definition, text, :normal)

  def cast_with_input(_caster, _target, _level, _definition, _text), do: {:error, :invalid_target}

  defp place(caster, {x, y}, level, definition, text, origin) do
    paid_return? =
      origin == :normal and match?(%PlayerState{}, caster) and definition.item_cost != []

    case SkillUnit.place(caster, definition.name, level, {x, y},
           origin: origin,
           state: %{paid_return?: paid_return?, message: text}
         ) do
      {:ok, _group} ->
        {:ok, caster}

      {:error, reason} ->
        if SkillUnit.paid_refusal?(reason), do: {:ok, caster}, else: {:error, reason}
    end
  end

  @impl Ground
  @spec on_place(Group.t()) :: {:ok, Ground.placement()}
  def on_place(%Group{center: center, level: level, caster_type: ct, caster_id: cid} = group) do
    definition = definition()
    {:ok, %{stats: stats}} = UnitRegistry.get_unit_info(ct, cid)

    {:ok,
     %{
       cells: [center],
       state: Trap.place_state(level, stats, group),
       interval: definition.hit_interval,
       duration: Definition.table_at_level(definition.unit_duration, level),
       unit_range: 1,
       visibility: Trap.visibility(:ht_talkiebox)
     }}
  end

  @impl Ground
  @spec on_interval(Group.t(), integer()) :: {:ok, Group.t()}
  def on_interval(
        %Group{state: %{trap: %TrapState{phase: :used}, message: message}} = group,
        _now
      )
      when is_binary(message) do
    announce(group, message)
  end

  def on_interval(%Group{} = group, _now), do: {:ok, group}

  @impl Ground
  @spec unit_targets(Group.t(), Ground.cell(), [{atom(), integer()}]) :: [{atom(), integer()}]
  def unit_targets(%Group{} = group, _cell, refs) do
    if Trap.armed?(group) and match?({:ok, _caster}, Trap.resolve_caster(group)),
      do: Enum.filter(refs, &triggers?(group, &1)),
      else: []
  end

  @impl Ground
  @spec on_unit_hit(Group.t(), Ground.cell(), {atom(), integer()}, integer()) :: {:ok, Group.t()}
  def on_unit_hit(%Group{} = group, _cell, _target, now) do
    if Trap.armed?(group), do: {:ok, activate(group, now)}, else: {:ok, group}
  end

  defp triggers?(%Group{caster_type: type, caster_id: id}, {type, id}), do: false

  defp triggers?(%Group{}, {unit_type, unit_id}) when unit_type in [:player, :homunculus] do
    case UnitRegistry.get_unit(unit_type, unit_id) do
      {:ok, {_module, state, _pid}} -> Unit.living?(state)
      _gone -> false
    end
  end

  defp triggers?(%Group{}, _ref), do: false

  defp activate(%Group{} = group, now) do
    %{Trap.transition(group, :used, now, @used_duration) | visibility: :public, next_tick_at: now}
  end

  defp announce(group, message) do
    case Storage.get_cells_by_group(group.group_id) do
      [%Cell{cell_id: cell_id} | _] ->
        {cx, cy} = group.center

        packet = %ChatLine{
          channel: :CHAT_LOCAL,
          sender_gid: cell_id,
          sender_name: "",
          text: if(String.valid?(message), do: message, else: ""),
          raw_text: message
        }

        Broadcast.to_in_range(group.map_name, cx, cy, Config.view_range(), packet)

        {:ok, %{group | state: %{group.state | message: nil}}}

      [] ->
        {:ok, group}
    end
  end
end
