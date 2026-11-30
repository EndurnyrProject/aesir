defmodule Aesir.ZoneServer.Mmo.Skills.Shared.WaterState do
  @moduledoc """
  The player "on water" state that Water Ball and Aqua Benedicta require to
  begin a cast.

  A player is on water while holding Deluge or Hidden Water, or while standing
  on a map water cell that no Land Protector covers. Standing on a Deluge or
  Hidden Water cell without its status does not count, and a Water Ball token
  laid over map water does not hide that water.
  """

  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @doc "Whether the player is in a water state."
  @spec water?(PlayerState.t()) :: boolean()
  def water?(%PlayerState{character_id: id, map_name: map_name, x: x, y: y}) do
    StatusStorage.has_status?(:player, id, :sc_deluge) or
      StatusStorage.has_status?(:player, id, :sc_suiton) or
      (map_water?(map_name, x, y) and not Storage.land_protected?(map_name, x, y))
  end

  defp map_water?(map_name, x, y) do
    case MapCache.get(map_name) do
      {:ok, map_data} -> MapData.check_cell(map_data, x, y, :chk_water)
      _missing -> false
    end
  end
end
