defmodule Aesir.ZoneServer.Mmo.Skills.Clown.Tarot do
  @moduledoc """
  Tarot eligibility, success gate and card effects over existing unit boundaries.

  Both modes use the weighted deck and an eight-percent-per-level success chance.
  The Emperium and battlefield-class monsters are refused. Pre-renewal additionally refuses Basilica holders;
  renewal's Sun grants a marker preventing further cards for thirty seconds.
  Unit mutations remain in the target's session and statuses use normal resistance.
  After the effects, the selected card is shown on the target, or on the caster
  for Lovers. Wheel's extra draws apply effects without showing additional cards.
  """

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.Coma
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit
  alias Aesir.ZoneServer.Mmo.Combat.EquipBreak
  alias Aesir.ZoneServer.Mmo.Skill.Caster
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skills.Clown.Formulas
  alias Aesir.ZoneServer.Mmo.Skills.Clown.TarotDeck
  alias Aesir.ZoneServer.Mmo.StatusEffect.ClearBuffs
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.Woe.CastleDb
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.Resource
  alias Aesir.ZoneServer.Unit.SpecialEffect
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @card_effects %{
    fool: :tarotcard1,
    magician: :tarotcard2,
    high_priestess: :tarotcard3,
    chariot: :tarotcard4,
    strength: :tarotcard5,
    lovers: :tarotcard6,
    wheel_of_fortune: :tarotcard7,
    hanged_man: :tarotcard8,
    death: :tarotcard9,
    temperance: :tarotcard10,
    devil: :tarotcard11,
    tower: :tarotcard12,
    star: :tarotcard13,
    sun: :tarotcard14
  }

  @status_cards [:magician, :strength, :sun, :hanged_man, :temperance, :star]

  @doc """
  Refuses protected targets, rolls success, and plays one card.

  A target immune to cards returns `:immune`; a protected target (the
  Emperium guarding a castle, a battlefield monster, a classic Basilica holder) fails as a
  missed roll does; a missing or dead target returns `:invalid_target`.
  """
  @spec play(struct(), Ref.t(), pos_integer()) ::
          {:ok, TarotDeck.card()} | {:error, :immune | :failed | :invalid_target}
  def play(caster, {type, id} = target, level) do
    with false <- StatusStorage.has_status?(type, id, :sc_tarotcard),
         :ok <- eligible(target),
         true <- Formulas.tarot_success?(level, &TarotDeck.roll/1) do
      card = TarotDeck.draw()
      _hp = resolve(card, caster, target, level, current_hp(target))
      source = if card == :lovers, do: caster_ref(caster), else: target
      SpecialEffect.play(source, Map.fetch!(@card_effects, card))
      {:ok, card}
    else
      true -> {:error, :immune}
      false -> {:error, :failed}
      {:error, _} = error -> error
    end
  end

  @doc """
  Applies a drawn card through combat, resource and status-effect boundaries,
  against the target as it is now.
  """
  @spec apply(TarotDeck.card(), struct(), Ref.t(), pos_integer()) :: :ok
  def apply(card, caster, target, level)
      when card in [:chariot, :devil, :tower, :lovers, :wheel_of_fortune, :death] do
    _hp = resolve(card, caster, target, level, current_hp(target))
    :ok
  end

  def apply(:fool, _caster, target, _level), do: Resource.drain_sp_percent(target, 100)

  def apply(:high_priestess, _caster, target, _level) do
    ClearBuffs.clear(target, [:buffs, :chem_protect])
  end

  def apply(:magician, caster, target, _level),
    do: status(caster, target, :sc_incmatkrate, val1: -50, duration: 30_000)

  def apply(:strength, caster, target, _level),
    do: status(caster, target, :sc_incatkrate, val1: -50, duration: 30_000)

  def apply(:sun, caster, target, level) do
    if GameMode.mode() == :renewal,
      do: status(caster, target, :sc_tarotcard, val1: level, duration: 30_000)

    for id <- [:sc_incatkrate, :sc_incmatkrate, :sc_inchitrate, :sc_incfleerate, :sc_incdefrate],
        do: status(caster, target, id, val1: -20, duration: 30_000)

    :ok
  end

  def apply(:hanged_man, caster, target, level) do
    id = Enum.random([:sc_ankle, :sc_freeze, :sc_stonewait])
    params = if id == :sc_ankle, do: [duration: 30_000], else: []
    status(caster, target, id, [val1: level] ++ params)
  end

  def apply(:temperance, caster, target, level),
    do: status(caster, target, :sc_confusion, val1: level, duration: 30_000)

  def apply(:star, caster, target, level), do: status(caster, target, :sc_stun, val1: level)

  # The cards that change the target's HP, or read it, resolve in draw order
  # against the HP the earlier cards of the same cast left (`hp`, nil when
  # unknown), as each one takes effect before the next is drawn. Returns the
  # HP this card leaves.
  defp resolve(:chariot, caster, target, level, hp) do
    hp = fixed_hit(caster, target, level, 1000, hp)
    if alive?(hp), do: break_equipment(target)
    hp
  end

  defp resolve(:devil, caster, target, level, hp) do
    hp = fixed_hit(caster, target, level, 6666, hp)

    if alive?(hp) do
      apply(:strength, caster, target, level)
      apply(:magician, caster, target, level)
      status(caster, target, :sc_curse, val1: 100, success_rate: level)
    end

    hp
  end

  defp resolve(:tower, caster, target, level, hp), do: fixed_hit(caster, target, level, 4444, hp)

  defp resolve(:lovers, caster, {type, id} = target, _level, hp) do
    {_source_type, source_id} = caster_ref(caster)
    DamageApplication.apply_heal(type, id, 2000, source_id)

    with {:ok, {_module, unit, pid}} when is_pid(pid) <- UnitRegistry.get_unit(type, id),
         true <- Unit.living?(unit),
         false <- Targeting.versus_map?(unit.map_name) do
      warp(type, unit, pid)
    end

    healed(target, hp)
  end

  defp resolve(:wheel_of_fortune, caster, target, level, hp),
    do:
      Enum.reduce(1..2, hp, fn _, hp -> resolve(TarotDeck.draw(), caster, target, level, hp) end)

  defp resolve(:death, caster, {type, id} = target, level, hp) do
    coma = Coma.attempt(type, id, rate: 10_000)

    unless corpse?(hp) do
      status(caster, target, :sc_curse, val1: level)
      status(caster, target, :sc_poison, val1: level)
    end

    if coma != :resisted and alive?(hp), do: 1, else: hp
  end

  # A card that only starts statuses starts none on a target an earlier card
  # of the cast killed.
  defp resolve(card, _caster, _target, _level, 0) when card in @status_cards, do: 0

  defp resolve(card, caster, target, level, hp) do
    apply(card, caster, target, level)
    hp
  end

  defp warp(:player, %{map_name: map}, pid) do
    case Cell.random_traversable(map) do
      {:ok, {x, y}} -> PlayerSession.warp(pid, map, x, y)
      {:error, _} -> :ok
    end
  end

  defp warp(:mob, _unit, pid), do: MobSession.teleport(pid)
  defp warp(_type, _unit, _pid), do: :ok

  defp caster_ref(caster) do
    adapter = Caster.for(caster)
    {adapter.unit_type(caster), adapter.id(caster)}
  end

  # A card's fixed damage lands at once; returns the HP it leaves.
  defp fixed_hit(caster, target, level, damage, hp) do
    case Combat.execute_misc_attack(caster, target,
           skill_id: 489,
           skill_level: level,
           base_damage: damage,
           fix_damage: true,
           report_hit: true
         ) do
      {:ok, %{coma?: true}} when is_integer(hp) -> 1
      {:ok, %{damage: dealt}} when is_integer(hp) -> max(hp - dealt, 0)
      _not_dealt -> hp
    end
  end

  defp alive?(nil), do: false
  defp alive?(hp), do: hp > 0

  defp corpse?(hp), do: hp == 0

  defp healed(_target, hp) when not is_integer(hp) or hp <= 0, do: hp

  defp healed({type, id}, hp) do
    with false <- DamageApplication.heal_refused?(type, id),
         {:ok, %{max_hp: max_hp}} when is_integer(max_hp) <- Combat.resolve_combatant(type, id) do
      min(hp + 2000, max_hp)
    else
      true -> hp
      _unknown -> hp + 2000
    end
  end

  defp current_hp({type, id}) do
    case UnitRegistry.get_unit(type, id) do
      {:ok, {_module, unit, _pid}} -> DelayedHit.hp(unit)
      _unknown -> nil
    end
  end

  defp break_equipment({:player, id}) do
    with {:ok, {_module, %PlayerState{stats: stats} = player, pid}} when is_pid(pid) <-
           UnitRegistry.get_unit(:player, id),
         true <- Unit.living?(player) do
      slot = Enum.random([:armor, :shield, :helm])

      10_000
      |> EquipBreak.resolve_slot({:player, id, stats}, slot)
      |> Enum.each(fn {:target, broken_slot} ->
        PlayerSession.break_equip(pid, EquipBreak.equipped_location(broken_slot))
      end)
    end

    :ok
  end

  defp break_equipment(_target), do: :ok

  defp status(caster, {type, id}, status_id, params) do
    {source_type, source_id} = caster_ref(caster)
    opts = [caster_id: source_id, source_type: source_type, owner_refresh: :notify]
    StatusInterpreter.apply_status(type, id, status_id, Keyword.merge(opts, params))
    :ok
  end

  defp eligible({type, id}) do
    case UnitRegistry.get_unit(type, id) do
      {:ok, {_module, unit, _pid}} ->
        cond do
          not Unit.living?(unit) -> {:error, :invalid_target}
          protected?(type, id, unit) -> {:error, :failed}
          true -> :ok
        end

      _ ->
        {:error, :invalid_target}
    end
  end

  # A card never reaches an Emperium guarding a castle, a battlefield monster,
  # or, in pre-renewal, a Basilica holder.
  defp protected?(type, id, unit) do
    castle_emperium?(unit) or battlefield?(unit) or
      (GameMode.mode() == :pre_renewal and StatusStorage.has_status?(type, id, :sc_basilica))
  end

  defp castle_emperium?(%MobState{mob_id: 1288, map_name: map_name}),
    do: match?({:ok, _castle}, CastleDb.by_map(map_name))

  defp castle_emperium?(_unit), do: false

  defp battlefield?(%MobState{} = mob), do: MobState.monster_class(mob) == :battlefield
  defp battlefield?(_unit), do: false
end
