defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgFeel do
  @moduledoc """
  Feeling the Sun Moon and Stars. The paid cast either reports an occupied
  slot or offers to remember the current map. Only confirmation writes it.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 427,
    name: :sg_feel,
    display_name: "Feeling the Sun Moon and Stars",
    max_level: 3,
    target_type: :self,
    damage_kind: :magic,
    damage_type: :no_damage,
    effect_source: :none,
    sp_cost: [100, 100, 100],
    cast_time: [renewal: [], pre_renewal: [1000, 1000, 1000]],
    fixed_cast_time: [renewal: [3000, 3000, 3000], pre_renewal: []]

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Menu
  alias Aesir.ZoneServer.Mmo.Skill.StarGladiator

  @behaviour Active
  @behaviour Menu

  @impl Active
  def cast(player, :self, level, definition) do
    slot = StarGladiator.slot(level)

    case StarGladiator.feeling(player.star_gladiator, slot) do
      nil ->
        id = rem(System.unique_integer([:positive, :monotonic]), 0xFFFFFFFF) + 1

        offer = %{
          skill_id: definition.id,
          kind: :OPTIONS,
          level: level,
          entry_ids: [id],
          labels: ["Remember #{player.map_name} for the #{slot}"],
          context: %{map_name: player.map_name, slot: slot}
        }

        {:ok, %{player | pending_menu_offer: offer}}

      name ->
        {:ok, %{player | pending_star_gladiator_info: {:existing, slot, name}}}
    end
  end

  @impl Menu
  def on_menu_reply(player, _, _), do: {:silent, player}

  @impl Menu
  def on_menu_reply(%{map_name: name} = player, %{id: id, extras: []}, level, %{
        menu: %{entry_ids: [id], context: %{map_name: name, slot: slot}}
      }) do
    with true <- slot == StarGladiator.slot(level),
         true <- player.action_state != :dead,
         {:ok, choices} <- StarGladiator.feel(player.star_gladiator, slot, name),
         {:ok, saved} <- StarGladiator.save(player, choices) do
      {:ok, %{saved | pending_star_gladiator_info: {:saved, slot, name}}}
    else
      false -> {:silent, player}
      {:error, :occupied} -> {:silent, player}
      {:error, _} -> {:error, :fail}
    end
  end

  def on_menu_reply(player, _, _, _), do: {:silent, player}
end
