defmodule Aesir.ZoneServer.Mmo.Skills.Alchemist.AmPotionpitcher do
  @moduledoc """
  Potion Pitcher (AM_POTIONPITCHER).

  A player throws the level's potion (Red, Orange, Yellow, White, then Blue) at
  itself, its own Homunculus, or a unit on its side (a party member, a member of
  its guild or an allied one, or a monster one of them summoned) for 1 SP with a
  0.5 s delay. The thrower reads the potion's script amounts without healing
  anyone and computes the whole recovery with `Combat.PotionRecovery`; a status
  the script starts lands on the recipient for half its duration. A deferred
  descriptor settles the potion and the cast costs, then the recipient takes the
  result as a plain heal (Frenzy refuses the HP).

  Every throw that reaches its recipient shows itself, then Heal's number with
  no source unless the throw restores only SP, then SP Recovery's number when
  it restores SP. The shown SP is counted before Asura recovery cancels it. A
  player's throw carries the shown amounts in its descriptor and is shown once
  the potion is settled, just before the recipient takes it, so a settlement
  that fails shows nothing.

  A monster throws its level's table amount on itself or a friend, with no
  potion; a throw at the Emperium heals nothing. A player can never target the
  Emperium.

  Aid Berserk Potion throws its potion through the functions here.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 231,
    name: :am_potionpitcher,
    requires: [],
    display_name: "Potion Pitcher",
    max_level: 5,
    target_type: :target_ally,
    damage_type: :no_damage,
    range: 9,
    sp_cost: List.duplicate(1, 5),
    after_cast_delay: List.duplicate(500, 5),
    damage_kind: :none

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.PotionRecovery
  alias Aesir.ZoneServer.Mmo.ItemManagement.CompiledItemScripts
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.ItemContainer
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.ScriptVitals
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @behaviour Active

  @potions %{1 => 501, 2 => 502, 3 => 503, 4 => 504, 5 => 505}
  @emperium 1_288
  @heal 28
  @sp_recovery 9

  # CompiledItemScripts is created at runtime by ScriptCompiler.compile_all!/1.
  @compile {:no_warn_undefined, CompiledItemScripts}

  @typedoc """
  A paid throw the thrower's session settles: the recipient, the HP and SP it
  takes, the HP and SP shown, and the damage the script dealt the thrower.
  """
  @type delivery ::
          {:potion_delivery, Unit.Ref.t(), {:potion, integer(), integer()},
           {integer(), integer()}, [ScriptVitals.damage()]}

  @doc """
  A player's throw at a Homunculus other than their own is refused silently
  before anything else is checked.
  """
  @impl Active
  @spec skilluse_check(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          :ok | {:error, :target_restricted}
  def skilluse_check(%PlayerState{} = caster, {:unit, {:homunculus, gid}}, _level, _definition) do
    case UnitRegistry.get_unit(:homunculus, gid) do
      {:ok, {HomunculusState, %HomunculusState{} = target, _pid}} ->
        if Targeting.direct_support?(caster, target), do: :ok, else: {:error, :target_restricted}

      _other ->
        {:error, :target_restricted}
    end
  end

  def skilluse_check(_caster, _target, _level, _definition), do: :ok

  @doc """
  The cast end accepts the thrower, the thrower's own Homunculus, and a unit on
  its side: a party member, a member of its guild or an allied one, or a monster
  one of them summoned, under the map's versus rules. Any other unit is the
  generic failure. A dead recipient passes here and the paid throw ends without
  effect.
  """
  @impl Active
  @spec validate(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          :ok | {:error, atom()}
  def validate(%PlayerState{character_id: id}, target, _level, _definition)
      when target in [:self, {:unit, id}, {:unit, {:player, id}}],
      do: :ok

  def validate(%PlayerState{} = caster, {:unit, {:homunculus, _gid}} = target, level, definition),
    do: skilluse_check(caster, target, level, definition)

  def validate(%PlayerState{} = caster, {:unit, _id} = target, _level, _definition) do
    with {:ok, unit} <- target_state(caster, target),
         true <- Targeting.ally?(caster, unit) do
      :ok
    else
      _no_ally -> {:error, :invalid_target}
    end
  end

  def validate(%MobState{}, _target, _level, _definition), do: :ok

  def validate(_caster, _target, _level, _definition), do: {:error, :invalid_target}

  @impl Active
  @spec cast(PlayerState.t() | MobState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:deferred, PlayerState.t(), tuple()}
          | {:skipped, PlayerState.t(), :target_dead}
          | {:ok, MobState.t()}
          | {:error, atom()}
  def cast(%PlayerState{} = caster, target, level, definition) do
    item_id = potion_for_level(level)

    with :ok <- validate(caster, target, level, definition),
         {:ok, unit} <- living_target(caster, target),
         index when not is_nil(index) <- ItemContainer.stackable_index(caster.inventory, item_id),
         recipient = PotionRecovery.recipient(unit, definition.id),
         {:ok, thrower, delivery} <- throw_potion(caster, recipient, item_id, definition),
         {:ok, inventory, change} <- ItemContainer.remove(caster.inventory, index, 1) do
      {:deferred, take_potion(caster, thrower, inventory, change), delivery}
    else
      :recipient_dead -> {:skipped, caster, :target_dead}
      nil -> {:error, :missing_potion}
      {:error, :not_found} -> {:error, :missing_potion}
      {:error, :insufficient_amount} -> {:error, :missing_potion}
      {:error, _reason} = error -> error
    end
  end

  def cast(%MobState{} = caster, target, level, definition) do
    case mob_recipient(caster, Active.target_unit_ref(caster, target), definition) do
      :emperium ->
        {:ok, caster}

      {:ok, recipient} ->
        {hp, sp} = PotionRecovery.monster_throw(level, recipient)
        show_throw(caster, target, level, recipient.ref, {hp, sp}, definition)
        deliver_from_mob(recipient.ref, hp, sp, caster.instance_id)
        {:ok, caster}

      :error ->
        {:error, :invalid_target}
    end
  end

  @doc """
  A throw at a skill unit heals nothing there, but a player still reads the
  potion's script and spends the potion; a missing potion is refused before
  anything is paid. A monster's throw has nothing to spend.
  """
  @impl Active
  def cast_at_skill_unit(%PlayerState{} = caster, target, level, definition) do
    item_id = potion_for_level(level)

    with index when not is_nil(index) <- ItemContainer.stackable_index(caster.inventory, item_id),
         {:ok, thrower} <- throw_at_skill_unit(caster, target, level, item_id, definition),
         {:ok, inventory, change} <- ItemContainer.remove(caster.inventory, index, 1) do
      {:ok, take_potion(caster, thrower, inventory, change)}
    else
      _missing -> {:error, :missing_potion}
    end
  end

  def cast_at_skill_unit(caster, {:unit, id} = target, level, definition) do
    recipient = PotionRecovery.skill_unit(id)
    shown = PotionRecovery.monster_throw(level, recipient)
    show_throw(caster, target, level, recipient.ref, shown, definition)
    {:ok, caster}
  end

  @doc "Throws a player's `item_id` at a skill unit: shown, with nothing to heal there."
  @spec throw_at_skill_unit(
          PlayerState.t(),
          {:unit, integer()},
          pos_integer(),
          pos_integer(),
          Definition.t()
        ) :: {:ok, PlayerState.t()} | {:error, term()}
  def throw_at_skill_unit(caster, {:unit, id} = target, level, item_id, definition) do
    recipient = PotionRecovery.skill_unit(id)

    with {:ok, thrower, {:potion_delivery, ref, _healed, shown, _damages}} <-
           throw_potion(caster, recipient, item_id, definition) do
      show_throw(caster, target, level, ref, shown, definition)
      {:ok, thrower}
    end
  end

  @doc """
  Runs `item_id`'s script for a throw at `recipient` and computes what it
  restores there. The thrower comes back with whatever the script did to it,
  beside the descriptor the thrower's session settles and delivers.
  """
  @spec throw_potion(PlayerState.t(), PotionRecovery.recipient(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t(), delivery()} | {:error, term()}
  def throw_potion(caster, recipient, item_id, definition) do
    with {:ok, potion, thrower, damages} <- run_script(caster, item_id, recipient.ref) do
      shown =
        caster
        |> PotionRecovery.thrower(definition.id)
        |> PotionRecovery.player_shown(recipient, potion)

      {hp, sp} = PotionRecovery.restored(shown, recipient)
      {:ok, thrower, {:potion_delivery, recipient.ref, {:potion, hp, sp}, shown, damages}}
    end
  end

  @doc """
  Shows a throw at `target` whose recipient is `ref`: the skill's own effect,
  then Heal's number with no source, then SP Recovery's number when SP is shown.
  A Potion Pitcher throw that restores neither still shows Heal's 0; any other
  shows Heal's number only for HP.
  """
  @spec show_throw(
          PlayerState.t() | MobState.t(),
          Active.target(),
          pos_integer(),
          Unit.Ref.t(),
          {non_neg_integer(), non_neg_integer()},
          Definition.t()
        ) :: :ok
  def show_throw(caster, target, level, ref, {hp, sp}, definition) do
    Effect.show(caster, target, level, definition)
    if heal_shown?(definition, hp, sp), do: Effect.show_as(0, ref, @heal, hp)
    if sp > 0, do: Effect.show_as(0, ref, @sp_recovery, sp)
    :ok
  end

  defp heal_shown?(%Definition{name: :am_potionpitcher}, hp, sp), do: hp > 0 or sp <= 0
  defp heal_shown?(_definition, hp, _sp), do: hp > 0

  # The script's own `heal` heals the thrower, so the throw commits the state
  # it left (and settles any HP damage it dealt after the commit).
  defp take_potion(caster, thrower, inventory, change) do
    %{
      thrower
      | inventory: inventory,
        pending_inventory_persist:
          caster.pending_inventory_persist ++ [{caster.inventory, inventory, change}]
    }
  end

  @doc "The potion a player throws at `level`."
  @spec potion_for_level(1..5) :: 501..505
  def potion_for_level(level), do: Map.fetch!(@potions, level)

  @doc """
  Reads the amounts `item_id`'s script declares when thrown: the last flat
  (`itemheal`) and the last percent (`percentheal`) heal, each rolled once.
  """
  @spec read_potion(PlayerState.t(), pos_integer()) ::
          {:ok, PotionRecovery.potion()} | {:error, term()}
  def read_potion(%PlayerState{} = caster, item_id) do
    with {:ok, potion, _thrower, _damages} <- run_script(caster, item_id, nil), do: {:ok, potion}
  end

  defp run_script(%PlayerState{} = caster, item_id, target_ref) do
    ctx = %Ctx{
      char_id: caster.character_id,
      account_id: caster.account_id,
      connection_pid: nil,
      game_state: caster,
      source: {:potion_pitch, item_id},
      potion_target: target_ref
    }

    case CompiledItemScripts.on_use(item_id, ctx) do
      %Ctx{status: {:error, _reason} = error} ->
        error

      %Ctx{session_effects: effects, game_state: thrower} ->
        potion = Enum.reduce(effects, %{hp: 0, sp: 0, per_hp: 0, per_sp: 0}, &record/2)
        {:ok, potion, thrower, for({:script_damage, damage} <- effects, do: damage)}
    end
  end

  defp record({:potion_pitch, :flat, hp, sp}, potion), do: %{potion | hp: hp, sp: sp}
  defp record({:potion_pitch, :percent, hp, sp}, potion), do: %{potion | per_hp: hp, per_sp: sp}
  defp record(_effect, potion), do: potion

  @doc """
  The live state of the unit a player throws at. A dead one ends the paid throw
  without effect or failure (`:recipient_dead`).
  """
  @spec living_target(PlayerState.t(), Active.target()) ::
          {:ok, PlayerState.t() | HomunculusState.t() | MobState.t()}
          | :recipient_dead
          | {:error, :invalid_target}
  def living_target(caster, target) do
    with {:ok, unit} <- target_state(caster, target),
         do: if(Unit.living?(unit), do: {:ok, unit}, else: :recipient_dead)
  end

  defp target_state(%PlayerState{character_id: id} = caster, target)
       when target in [:self, {:unit, id}, {:unit, {:player, id}}],
       do: {:ok, caster}

  defp target_state(_caster, {:unit, {type, id}}), do: registered(type, id)

  defp target_state(_caster, {:unit, id}) do
    with {:error, :invalid_target} <- registered(:player, id), do: registered(:mob, id)
  end

  defp registered(type, id) do
    case UnitRegistry.get_unit(type, id) do
      {:ok, {_module, state, _pid}} -> {:ok, state}
      _missing -> {:error, :invalid_target}
    end
  end

  defp mob_recipient(%MobState{instance_id: id} = caster, {:mob, id}, definition),
    do: throw_at(caster, definition)

  defp mob_recipient(_caster, {type, id}, definition) do
    case UnitRegistry.get_unit(type, id) do
      {:ok, {_module, state, _pid}} -> throw_at(state, definition)
      _missing -> :error
    end
  end

  defp throw_at(%MobState{mob_data: %{id: @emperium}}, _definition), do: :emperium
  defp throw_at(state, definition), do: {:ok, PotionRecovery.recipient(state, definition.id)}

  defp deliver_from_mob({:mob, id}, hp, _sp, source_id),
    do: Combat.apply_heal(:mob, id, hp, source_id)

  defp deliver_from_mob({type, id}, hp, sp, source_id),
    do: Combat.apply_heal(type, id, {:potion, hp, sp}, source_id)
end
