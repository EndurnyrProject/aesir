defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Fusion do
  @moduledoc "Union grants flight in place of Spirit and survives death."
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_fusion,
    no_dispel: false,
    no_clear_buff: false,
    option: :flying,
    end_on_start: [:sc_spirit],
    remove_on_death: false,
    calc_flags: [:speed]

  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @doc "Whether the player holds Union."
  @spec active?(non_neg_integer()) :: boolean()
  def active?(id), do: StatusStorage.has_status?(:player, id, :sc_fusion)

  @doc "Charges at weapon finalization, before damage absorption or delayed delivery."
  @spec charge(Combatant.t(), atom(), atom(), map() | nil) :: :ok
  def charge(_, _, :perfect_dodge, _), do: :ok
  def charge(_, _, _, %{plant: _}), do: :ok

  def charge(%Combatant{unit_type: :player, unit_id: id}, target_type, _, _) do
    with true <- active?(id), {:ok, pid} <- UnitRegistry.get_player_pid(id) do
      PlayerSession.fusion_loss(pid, target_type)
    end

    :ok
  end

  def charge(_, _, _, _), do: :ok

  @doc "Each charge reads the HP left by earlier attacks, including another target of this cast."
  @spec loss(atom(), non_neg_integer(), non_neg_integer()) :: non_neg_integer()
  def loss(:player, hp, maximum) when hp * 100 <= maximum * 20, do: hp
  def loss(:player, _hp, maximum), do: div(maximum, 13)
  def loss(_target, _hp, maximum), do: div(2 * maximum, 100)

  @impl true
  def modifiers(_, _), do: %{move_haste2: 25}
end
