defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Gospel do
  @moduledoc """
  Battle Chant caster lock (SC_GOSPEL, caster side).

  While chanting, the Paladin cannot move or cast any skill other than Gospel
  itself (recasting ends the chant), and every 10 seconds pays 30 HP and 20 SP
  at levels 1-5 or 45 HP and 35 SP at levels 6-10. When the upkeep cannot be
  paid the chant ends. `val2` holds the Gospel field's group id: ending the
  status tears the field down, and the field ending removes this status, so
  either side may finish first. The chant also ends whenever its holder
  leaves its map (any warp), on Silence
  (declared on `sc_silence`), on Dispel and on death.

  Starting the chant wipes its holder's buffs, debuffs and chemical protection
  first, before the chant itself is stored.

  The reference keeps the caster lock, the enemy slow and a script's start with
  neither side on one status id told apart by `val4`; Aesir's status properties
  are static per definition, so the enemy half lives on `sc_gospel_slow` and the
  sideless one on `sc_gospel_neutral`, every one naming this status as its
  reference status. A unit holds at most one: a chanting holder takes no other,
  and otherwise the held one stays only when its `val1` is greater. Identical in
  both game modes.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_gospel,
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:remove_on_hermode],
    no_save: true,
    bypass_resistance: true,
    target_types: [:player],
    properties: [:prevents_movement, :prevents_skills],
    allow_skills: [369],
    tick_interval: 10_000,
    icon: :gospel,
    reference_status: :sc_gospel

  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.StatusEffect.ClearBuffs
  alias Aesir.ZoneServer.Mmo.StatusEffect.Definition
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @impl true
  @spec on_tick(Definition.target(), StatusEntry.t(), Definition.context()) ::
          {:ok, StatusEntry.t()} | :remove
  def on_tick({:player, id}, %StatusEntry{val1: level} = entry, _context) do
    with {:ok, {_module, _state, pid}} when is_pid(pid) <- UnitRegistry.get_unit(:player, id),
         :ok <- PlayerSession.try_consume_vitals(pid, upkeep(level)) do
      {:ok, entry}
    else
      _unpaid -> :remove
    end
  end

  # The reference's `val4` sides of Gospel.
  @bct_self 0x010000
  @bct_enemy 0x020000

  @doc """
  Which side of Gospel a script's start selects from the reference's `val4`:
  the chant, the enemy slow, or neither.
  """
  @spec script_side(keyword()) :: :self | :enemy | :none
  def script_side(params) do
    case Keyword.get(params, :val4, 0) do
      @bct_self -> :self
      @bct_enemy -> :enemy
      _neither -> :none
    end
  end

  @doc """
  The reference's overlap for every variant of Gospel: a chanting holder takes
  no other Gospel, and otherwise the held one stays only when its `val1` is
  greater.
  """
  @impl true
  @spec overlap(Definition.target(), StatusEntry.t(), StatusEntry.t()) :: Definition.overlap()
  def overlap(_target, %StatusEntry{type: :sc_gospel}, _incoming), do: :fail
  def overlap(_target, held, incoming), do: Definition.level_overlap(metadata(), held, incoming)

  # The reference keeps the field's group in `val3`; the chant keeps it in `val2`.
  @impl true
  def script_variant(_holder_id, params) do
    if script_side(params) == :self,
      do: {:ok, Keyword.merge(params, val2: Keyword.get(params, :val3, 0), val3: 0)},
      else: :other
  end

  @impl true
  def on_apply(_target, instance, %{loaded: true}), do: {:ok, instance}

  def on_apply(target, instance, _context) do
    :ok = ClearBuffs.clear(target, [:buffs, :debuffs, :chem_protect])
    {:ok, instance}
  end

  @impl true
  @spec on_expire(Definition.target(), StatusEntry.t(), Definition.context()) :: :ok
  def on_expire(_target, %StatusEntry{val2: group_id}, _context)
      when is_integer(group_id) and group_id > 0,
      do: Unit.destroy_async(group_id)

  def on_expire(_target, _entry, _context), do: :ok

  defp upkeep(level) when level > 5, do: [hp: 45, sp: 35]
  defp upkeep(_level), do: [hp: 30, sp: 20]
end
