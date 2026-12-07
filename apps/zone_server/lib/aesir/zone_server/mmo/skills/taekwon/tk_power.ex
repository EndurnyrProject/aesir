defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.TkPower do
  @moduledoc """
  Kihop (TK_POWER) raises a player's weapon base attack before the skill
  ratio, for normal attacks and every skill that takes the ordinary weapon
  base (not a skill with its own base, such as a shield skill, Sacrifice or
  renewal Spiral Pierce).

  Renewal: 20% per level, to each attack part, party or not. Pre-renewal: 2%
  per level for each other member of the player's party on its map, online and
  on the map (none when the player has no party).
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 424,
    name: :tk_power,
    hit: :normal,
    display_name: "Kihop",
    max_level: 5,
    target_type: :passive,
    damage_type: :damage

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Party.Member
  alias Aesir.ZoneServer.Party.State, as: PartyState
  alias Aesir.ZoneServer.Unit.SpatialIndex

  @doc "The percent Kihop adds to `attacker`'s weapon base attack in `mode`."
  @spec atk_rate(Combatant.t(), GameMode.t()) :: non_neg_integer()
  def atk_rate(%Combatant{unit_type: :player, kihop_level: level}, :renewal) when level > 0,
    do: 20 * level

  def atk_rate(
        %Combatant{unit_type: :player, kihop_level: level, party_id: party_id} = attacker,
        :pre_renewal
      )
      when level > 0 and party_id > 0 do
    case PartyManager.get(party_id) do
      {:ok, %PartyState{} = party} -> 2 * level * others_on_map(party, attacker)
      {:error, :not_found} -> 0
    end
  end

  def atk_rate(%Combatant{}, _mode), do: 0

  # The members other than the attacker that stand on its map: online, and
  # placed there rather than between a warp and its landing.
  defp others_on_map(party, %Combatant{unit_id: id, map_name: map_name}) do
    party
    |> PartyState.online_members()
    |> Enum.count(fn %Member{char_id: char_id} ->
      char_id != id and
        match?({:ok, {_x, _y, ^map_name}}, SpatialIndex.get_unit_position(:player, char_id))
    end)
  end
end
