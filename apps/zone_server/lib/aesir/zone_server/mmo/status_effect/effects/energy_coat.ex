defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.EnergyCoat do
  @moduledoc """
  Energy Coat (SC_ENERGYCOAT).

  A self-cast buff that absorbs part of every incoming hit it covers at the cost
  of SP. In the common damage stage, after Blinding Mist and before Mental
  Strength, it charges `(10 + 5*per) * max_sp / 1000` SP and then removes
  `damage * 6 * (1 + per) / 100` (truncated) from the hit. `per` is the holder's
  SP band: their SP as a whole percentage of max SP, less one, divided into
  20-point intervals (truncated toward zero). The subtracted point matters at
  the boundaries - a holder at exactly 40% SP sits in the band below it - and it
  makes a full SP bar the topmost band.

  A charge the holder cannot pay, or one that rounds to zero SP, takes nothing
  and ends the status, but the hit is still reduced. Each charge is decided on
  the SP left by every earlier charge, even one the holder's session has not
  debited yet: the entry's state keeps the SP its charges took (`:charged`),
  and the holder's published SP records how much of it it already includes
  (`coat_debits`). So each hand of a weapon swing, and each of several hits
  landing together, is charged on what the earlier ones left.
  Cart Termination is never covered; other hits it does not cover pass through
  unchanged.

  Renewal: the coat covers both weapon and magic damage. Pre-renewal: weapon
  damage only. In both modes it also covers a spell of the holder's own that its
  target's equipment reflected (`soak/4`).
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_energycoat,
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:remove_on_hermode],
    properties: [:buff],
    target_types: [:player],
    duration: 300_000,
    icon: :energycoat,
    opt3: :energycoat

  import Aesir.ZoneServer.Mmo.StatusEffect.Helpers, only: [put_state: 3]

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat.DamageShared
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Stats.CurrentState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @doc """
  Whether a hit of `dmg_type` is covered by the coat in `mode`.

  Renewal covers weapon and magic hits; classic covers weapon hits only.
  """
  @spec absorbs?(GameMode.t(), atom()) :: boolean()
  def absorbs?(_mode, :physical), do: true
  def absorbs?(mode, :magic), do: mode == :renewal
  def absorbs?(_mode, _dmg_type), do: false

  @cart_termination 485

  @impl true
  def absorb_damage(target, instance, %{damage: damage, dmg_type: dmg_type} = hit, %{
        target: stats
      }) do
    if (DamageShared.weapon_hit?(hit) or (dmg_type == :magic and GameMode.mode() == :renewal)) and
         Map.get(hit, :skill_id) != @cart_termination do
      soak(target, instance, damage, stats)
    else
      {:ok, damage, instance}
    end
  end

  def absorb_damage(_target, instance, %{damage: damage}, _context), do: {:ok, damage, instance}

  @doc """
  Charges the coat for one hit it covers and takes its share of `damage`, given
  the holder's SP in `stats`. The charge does not depend on the damage: a hit
  already reduced to nothing still pays it.
  """
  # The charge is claimed on the entry before the debit is sent, so a
  # concurrent hit either sees it or loses the compare-and-swap and retries.
  @spec soak({:player, integer()}, StatusEntry.t(), integer(), map()) ::
          {:remove, integer()} | {:ok, integer(), StatusEntry.t()}
  def soak({:player, id} = target, instance, damage, %{sp: sp, max_sp: max_sp} = stats) do
    case StatusStorage.get_status(:player, id, :sc_energycoat) do
      %StatusEntry{generation: generation} = current ->
        charged = charged(current)
        sp = unclaimed_sp(current, sp, stats[:coat_debits])
        per = div(div(100 * sp, max_sp) - 1, 20)
        charge = div((10 + 5 * per) * max_sp, 1_000)
        reduced = damage - div(damage * 6 * (1 + per), 100)

        cond do
          charge <= 0 or charge > sp ->
            {:remove, reduced}

          claim(id, current, charged + charge) ->
            debit(id, generation, charge)
            {:ok, reduced, instance}

          true ->
            soak(target, instance, damage, stats)
        end

      nil ->
        {:ok, damage, instance}
    end
  end

  @doc """
  Counts an SP `amount` the holder's session is about to pay for something else,
  so the coat judges the hit that follows with the SP it leaves. Returns the coat
  generation it was counted under, which the session records with the payment
  (`HealthHandler.settle_kaahi/3`), or nil without a coat or that much SP.
  """
  @spec reserve(integer(), pos_integer(), CurrentState.t()) :: pos_integer() | nil
  def reserve(id, amount, %{sp: sp, coat_debits: debits} = vitals) do
    with %StatusEntry{} = current <- StatusStorage.get_status(:player, id, :sc_energycoat),
         true <- unclaimed_sp(current, sp, debits) >= amount do
      if claim(id, current, charged(current) + amount),
        do: current.generation,
        else: reserve(id, amount, vitals)
    else
      _nothing_to_count -> nil
    end
  end

  defp unclaimed_sp(coat, sp, debits),
    do: max(0, sp - (charged(coat) - Stats.debited(debits, coat.generation)))

  defp charged(coat), do: Map.get(coat.state, :charged, 0)

  defp claim(id, current, charged) do
    updated = put_state(current, :charged, charged)
    StatusStorage.replace_status_if_current(:player, id, :sc_energycoat, current, updated)
  end

  defp debit(id, generation, charge) do
    case UnitRegistry.get_unit(:player, id) do
      {:ok, {_module, _state, pid}} -> PlayerSession.debit_energy_coat(pid, generation, charge)
      {:error, :not_found} -> :ok
    end
  end
end
