defmodule Aesir.ZoneServer.Unit.Player.Handlers.WarmthHandler do
  @moduledoc """
  Runs one Warmth strike at a time in the caster session. The target owner
  reports its settled cell before the next fee or boss roll. A pass arriving
  during a push waits behind all targets of the current pass.
  """
  alias Aesir.Commons.Utils.ServerTick
  alias Aesir.ZoneServer.Mmo.Combat.SkillAttack
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.Warmth
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.HealthHandler
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Resource

  @doc "Enqueues the selected targets in field order, dropping passes from a retired group."
  @spec pass(SessionState.t(), non_neg_integer(), integer(), [Warmth.selection()]) ::
          SessionState.t()
  def pass(%SessionState{} = state, id, time, targets) do
    if active(state.game_state, id) do
      queue = Enum.map(targets, &{time, &1})

      case state.warmth do
        %{id: ^id} = work ->
          %{state | warmth: %{work | rest: work.rest ++ queue}}

        nil ->
          take(state, id, queue)

        old ->
          Process.demonitor(old.monitor, [:flush])
          take(%{state | warmth: nil}, id, queue)
      end
    else
      state
    end
  end

  @doc "Resumes only the exact attempt that owns this reply."
  @spec settled(SessionState.t(), reference(), term()) :: SessionState.t()
  def settled(%SessionState{warmth: %{token: token} = work} = state, token, result) do
    Process.demonitor(work.monitor, [:flush])
    state = %{state | warmth: nil}

    if result == {:alive, work.target.cell} do
      run(state, work)
    else
      take(state, work.id, work.rest)
    end
  end

  def settled(state, _, _), do: state

  @doc "Observes a player or companion after the queued drain or displacement."
  @spec observe(SessionState.t(), {pid(), reference()}, Warmth.selection()) :: SessionState.t()
  def observe(%SessionState{} = state, payload, target) do
    Warmth.deferred(payload, current(target) || :gone)
    state
  end

  defp take(state, _, []), do: state

  defp take(state, id, [{time, target} | rest]) do
    run(state, %{id: id, time: time, target: target, rest: rest, attempt: nil})
  end

  defp run(%{game_state: player} = state, work) do
    with group when not is_nil(group) <- active(player, work.id),
         %_{} = unit <- current(work.target),
         true <- adjacent?(group.center, work.target.cell),
         :ok <- Targeting.validate_field_target(group, player, unit) do
      sp = player.stats.current_state.sp
      attempt = work.attempt || Warmth.start(kind(unit), sp)
      step(state, group, %{work | attempt: %{attempt | sp: sp}})
    else
      _ -> take(state, work.id, work.rest)
    end
  end

  defp active(player, id) do
    with true <- Unit.living?(player),
         %{val4: ^id} <- StatusStorage.get_status(:player, player.character_id, :sc_warm),
         %{caster_type: :player, caster_id: caster, map_name: map, skill_id: skill} = group
         when caster == player.character_id and map == player.map_name and skill in 428..430 <-
           Storage.get(id) do
      group
    else
      _ -> nil
    end
  end

  defp current(%{ref: ref, owner: owner} = target) do
    with {:ok, ^owner, unit, _} <- TargetResolver.resolve(ref),
         ^target <- Warmth.select(ref, unit, owner),
         true <- Unit.living?(unit) do
      unit
    else
      _ -> nil
    end
  end

  defp adjacent?({x, y}, {tx, ty}), do: abs(x - tx) <= 1 and abs(y - ty) <= 1
  defp kind(%MobState{} = mob), do: if(MobState.is_boss?(mob), do: :boss, else: :monster)
  defp kind(%Aesir.ZoneServer.Unit.Player.PlayerState{}), do: :player
  defp kind(_), do: :monster

  defp step(state, group, work) do
    case Warmth.next(work.attempt) do
      :done ->
        take(state, work.id, work.rest)

      :skip ->
        step(state, group, advance(work, :skipped))

      :expire ->
        Manager.destroy_async(work.id)
        state

      :drain ->
        Resource.drain_sp(work.target.ref, Warmth.drain_amount())
        wait(state, advance(work, :drained), make_ref())

      {:strike, offset} ->
        strike(state, group, work, offset)
    end
  end

  defp advance(work, outcome), do: %{work | attempt: Warmth.advance(work.attempt, outcome)}

  defp strike(state, group, work, offset) do
    {:reply, :ok, paid} = HealthHandler.try_consume_sp(Warmth.fee(), state)
    token = make_ref()

    options = [
      skill_id: group.skill_id,
      skill_level: group.level,
      skill_ratio: 100,
      skip_range: true,
      base_distance: Warmth.push_distance(),
      origin: group.center,
      server_tick: ServerTick.add(work.time, offset),
      stamp: work.target.stamp,
      observer: {Warmth, {self(), token}}
    ]

    case SkillAttack.execute_field_skill_attack(paid.game_state, work.target.ref, group, options) do
      :ok -> wait(paid, advance(work, :struck), token)
      {:error, _} -> take(paid, work.id, work.rest)
    end
  end

  defp wait(state, work, token) do
    target = work.target

    unless match?({:mob, _}, target.ref) do
      send(target.owner, {:warmth_observe, {self(), token}, target})
    end

    pending = Map.merge(work, %{monitor: Process.monitor(target.owner), token: token})
    %{state | warmth: pending}
  end
end
