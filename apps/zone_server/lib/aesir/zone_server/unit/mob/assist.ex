defmodule Aesir.ZoneServer.Unit.Mob.Assist do
  @moduledoc """
  A monster's call for help on a basic swing. Calling, answering and following
  a master's target share the same link interval.
  """

  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Map.LineOfSight
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @doc "Whether the monster's current mode and link interval allow it to call or answer."
  @spec ready?(MobState.t(), integer()) :: boolean()
  def ready?(state, now),
    do: now - state.last_linktime >= 1_000 and MobState.mode?(state, :assist)

  @doc "A ready attacker spends its interval even if no ally answers."
  @spec call(MobState.t(), Ref.t(), integer()) :: MobState.t()
  def call(state, target_ref, now) do
    :mob
    |> SpatialIndex.get_units_in_range(state.map_name, state.x, state.y, Config.assist_range())
    |> Enum.each(fn id ->
      with true <- id != state.instance_id,
           {:ok, {_, %MobState{} = ally, pid}} when is_pid(pid) <- UnitRegistry.get_unit(:mob, id),
           true <- eligible?(ally, state.mob_id, now),
           true <- LineOfSight.clear?(state.map_name, {state.x, state.y}, {ally.x, ally.y}) do
        MobSession.assist(pid, state.mob_id, target_ref, now)
      end
    end)

    %{state | last_linktime: now}
  end

  @doc "Checked again on delivery because the ally may have acquired a target since the swing."
  @spec eligible?(MobState.t(), integer(), integer()) :: boolean()
  def eligible?(
        %MobState{mob_id: mob_id, target_ref: nil, loot_target_id: nil} = state,
        mob_id,
        now
      ),
      do: MobState.living?(state) and ready?(state, now)

  def eligible?(_state, _mob_id, _now), do: false
end
