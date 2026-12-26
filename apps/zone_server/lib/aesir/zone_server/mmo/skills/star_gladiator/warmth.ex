defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.Warmth do
  @moduledoc """
  One target's Warmth pass. Each attempt waits for the previous one to settle.
  A skip consumes time but no SP. Movement or death ends just this target's pass.
  """
  alias Aesir.Commons.Utils.ServerTick
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.Ground
  alias Aesir.ZoneServer.Mmo.Skill.StarGladiator
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skill.Unit, as: Field
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.LifecyclePolicy
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Miracle
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @pass_ms 100
  @interval_ms 20
  @fee 2

  @type target :: :player | :monster | :boss
  @type draw :: (pos_integer() -> pos_integer())
  @type attempt :: %{
          target: target(),
          sp: non_neg_integer(),
          offset: non_neg_integer(),
          draw: draw()
        }
  @type outcome :: :skipped | :drained | :struck | :moved | :dead | :gone

  @type selection :: %{
          ref: Ref.t(),
          owner: pid(),
          cell: {integer(), integer()},
          stamp: {String.t(), integer() | nil}
        }

  @doc "Checks the field and map before paying for the cast."
  @spec requirement(
          PlayerState.t(),
          StarGladiator.slot(),
          Active.target(),
          pos_integer(),
          Definition.t()
        ) :: :ok | {:error, :failed}
  def requirement(player, slot, target, level, definition) do
    id = player.character_id

    if not StatusStorage.has_status?(:player, id, :sc_warm) and
         (Miracle.active?(id) or
            StarGladiator.marked?(player.star_gladiator, slot, player.map_name)) do
      :ok
    else
      Effect.show(player, target, level, definition, {:error, :failed})
      {:error, :failed}
    end
  end

  @doc "Clears previous fields before placement, binding the indicator only to a live group."
  @spec cast(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()} | {:error, atom()}
  def cast(%module{} = caster, _, level, definition) do
    type = module.get_unit_type(caster)
    id = module.get_unit_id(caster)
    Storage.get_groups_by_caster(type, id) |> Enum.each(&Field.destroy(&1.group_id))

    case Field.place(caster, definition.name, level, {caster.x, caster.y}) do
      {:ok, group} ->
        bind(group)
        {:ok, caster}

      {:error, reason} = error ->
        if Field.paid_refusal?(reason), do: {:ok, caster}, else: error
    end
  end

  defp bind(group) do
    case Interpreter.apply_status(group.caster_type, group.caster_id, :sc_warm,
           val1: group.level,
           val4: group.group_id,
           caster_id: group.caster_id,
           source_type: group.caster_type,
           duration: group.expires_at - group.created_at
         ) do
      :ok -> if is_nil(Storage.get(group.group_id)), do: on_expire(group)
      {:error, _} -> Field.destroy(group.group_id)
    end
  end

  @doc "Places a single moving cell with five attempts per manager pass."
  @spec on_place(Group.t()) :: {:ok, Ground.placement()}
  def on_place(group) do
    {:ok, definition} = Catalog.by_id(group.skill_id)

    {:ok,
     %{
       cells: [group.origin],
       state: %{ignore_land_protector: true, follows_caster: true},
       interval: @interval_ms,
       initial_delay: 0,
       duration: Definition.table_at_level(definition.duration, group.level),
       lifecycle_policy: %LifecyclePolicy{on_caster_death: :expire}
     }}
  end

  @doc "Hands a single ordered snapshot of the nearby enemies to the caster."
  @spec on_interval(Group.t(), integer()) :: {:ok | :expire, Group.t()}
  def on_interval(%Group{center: {x, y}} = group, _) do
    case UnitRegistry.get_unit(group.caster_type, group.caster_id) do
      {:ok, {_, caster, pid}} when is_pid(pid) ->
        targets =
          for {type, id} = ref <-
                SpatialIndex.units_in_area(group.map_name, x - 1, y - 1, x + 1, y + 1),
              type in [:mob, :player, :homunculus],
              {:ok, {_, unit, owner}} <- [UnitRegistry.get_unit(type, id)],
              is_pid(owner),
              :ok == Targeting.validate_field_target(group, caster, unit),
              do: select(ref, unit, owner)

        if targets != [], do: send(pid, {:warmth_pass, group.group_id, ServerTick.now(), targets})
        {:ok, group}

      _ ->
        {:expire, group}
    end
  end

  @doc "A late expiry cannot remove a new field's status."
  @spec on_expire(Group.t()) :: :ok
  def on_expire(%Group{caster_type: type, caster_id: id, group_id: group_id}) do
    case StatusStorage.get_status(type, id, :sc_warm) do
      %{val4: ^group_id} = held -> Interpreter.remove_status_if_current(type, id, :sc_warm, held)
      _ -> :ok
    end

    :ok
  end

  @doc "Captures identity and cell from the same observation that selected the target."
  @spec select(Ref.t(), struct(), pid()) :: selection()
  def select(ref, unit, pid) do
    %{
      ref: ref,
      owner: pid,
      cell: {unit.x, unit.y},
      stamp: {unit.map_name, Map.get(unit, :deferred_epoch)}
    }
  end

  @doc "Reports the actual outcome after the monster has handled the hit and push."
  @spec deferred({pid(), reference()}, MobState.t() | :gone) :: :ok
  def deferred({owner, token}, unit) do
    outcome =
      cond do
        unit == :gone -> :gone
        Unit.living?(unit) -> {:alive, {unit.x, unit.y}}
        true -> :dead
      end

    send(owner, {:warmth_settled, token, outcome})
    :ok
  end

  @doc "Caster SP charged for one non-skipped weapon strike."
  @spec fee() :: pos_integer()
  def fee, do: @fee

  @doc "Starts a pass with the caster's available SP."
  @spec start(target(), non_neg_integer(), draw()) :: attempt()
  def start(target, sp, draw \\ &:rand.uniform/1),
    do: %{target: target, sp: sp, offset: 0, draw: draw}

  @doc "Decides only the current attempt, returning the strike's time offset."
  @spec next(attempt()) :: :done | :skip | :drain | :expire | {:strike, non_neg_integer()}
  def next(%{offset: offset}) when offset >= @pass_ms, do: :done
  def next(%{target: :player}), do: :drain

  def next(attempt) do
    cond do
      attempt.target == :boss and attempt.draw.(5) <= 4 -> :skip
      attempt.sp < @fee -> :expire
      true -> {:strike, attempt.offset}
    end
  end

  @doc "Advances past a settled attempt."
  @spec advance(attempt(), outcome()) :: attempt()
  def advance(attempt, outcome) when outcome in [:moved, :dead, :gone],
    do: %{attempt | offset: @pass_ms}

  def advance(attempt, outcome) do
    fee = if outcome == :struck, do: @fee, else: 0
    %{attempt | offset: attempt.offset + @interval_ms, sp: attempt.sp - fee}
  end

  @doc "SP lost by an enemy player per attempt."
  @spec drain_amount() :: pos_integer()
  def drain_amount, do: 10

  @doc "A monster strike adds zero to three cells to the two-cell push."
  @spec push_distance(draw()) :: 2..5
  def push_distance(draw \\ &:rand.uniform/1), do: 1 + draw.(4)
end
