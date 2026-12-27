defmodule Aesir.ZoneServer.Mmo.Skill.TimedStatus do
  @moduledoc "Checks the caster and captured targets of delayed status attempts."

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @doc "The casting session must still be alive on the same map and life."
  @spec current?(Active.caster(), map()) :: boolean()
  def current?(caster, impact) do
    Unit.living?(caster) and caster.map_name == impact.map_name and
      caster.deferred_epoch == Map.get(impact, :deferred_epoch, caster.deferred_epoch) and
      placed?(Active.target_unit_ref(caster, :self), impact)
  end

  @doc "The original target may move outside the area, but may not leave the map."
  @spec present?(Ref.t(), map()) :: boolean()
  def present?({type, id} = ref, impact) do
    case UnitRegistry.get_unit(type, id) do
      {:ok, {_module, state, pid}} when is_pid(pid) ->
        Process.alive?(pid) and Unit.living?(state) and state.map_name == impact.map_name and
          placed?(ref, impact)

      _ ->
        false
    end
  end

  # A warp detaches the unit before the registry snapshot changes maps.
  defp placed?({type, id}, %{deferred_epoch: _, map_name: map}) do
    match?({:ok, {_, _, ^map}}, SpatialIndex.get_unit_position(type, id))
  end

  defp placed?(_ref, _unstamped), do: true
end
