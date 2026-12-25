defmodule Aesir.ZoneServer.Mmo.Skill.EsSpell do
  @moduledoc """
  The target rule, element, cost and strike shared by the Soul Linker's Es-
  spells, the same in both modes.

  A player may cast them on monsters only. Any other target refuses the cast
  after its cost is paid: the caster is stunned for exactly half a second, which
  no defense avoids or shortens, and sees the skill fail. Casters that are not
  players follow no such rule.

  The spells take the element of the weapon endow their dealer holds, and are
  neutral without one whatever its weapon, arrow or cards. A reflected spell
  takes the reflector's endow.
  """

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.DamageShared
  alias Aesir.ZoneServer.Mmo.Combat.MagicDefense
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.CastConditions
  alias Aesir.ZoneServer.Mmo.Skill.Caster
  alias Aesir.ZoneServer.Mmo.Skill.Cost
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.SpiritLink
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Ref

  @kaina 466
  @stun_duration 500
  @granting_level 7

  @typedoc "How a strike settles its cast, as `c:Active.cast/4` documents."
  @type outcome ::
          {:ok, Active.caster()}
          | {:failed, PlayerState.t(), :skill_failed}
          | {:error, atom()}

  @doc "Refuses a player's cast on anything but a monster; `level` is the stun's."
  @spec gate(Active.caster(), Active.target(), pos_integer()) ::
          :ok | {:failed, Active.caster(), :skill_failed}
  def gate(caster, target, level \\ 1)

  def gate(%PlayerState{} = caster, target, level) do
    case Active.target_unit_ref(caster, target) do
      {:mob, _id} ->
        :ok

      _not_a_monster ->
        stun(caster, level)
        {:failed, caster, :skill_failed}
    end
  end

  def gate(_caster, _target, _level), do: :ok

  @doc "Starts an accepted Es- status and shows the result without failing the paid cast."
  @spec cast_status(Active.caster(), Active.target(), pos_integer(), Definition.t()) :: outcome()
  def cast_status(caster, target, level, definition) do
    with :ok <- gate(caster, target, level) do
      {source_type, caster_id} = CastConditions.caster_ref(caster)
      {type, id} = Active.target_unit_ref(caster, target)

      outcome =
        StatusInterpreter.apply_status(type, id, definition.status,
          val1: level,
          caster_id: caster_id,
          source_type: source_type,
          duration: Definition.table_at_level(definition.duration, level)
        )

      Effect.show(caster, target, level, definition, outcome)
      {:ok, caster}
    end
  end

  @doc "A repeat against a holder stuns the caster and breaks the holder's Eswoo instead."
  @spec cast_breakable_status(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          outcome()
  def cast_breakable_status(caster, target, level, definition) do
    {type, id} = Active.target_unit_ref(caster, target)

    if StatusStorage.has_status?(type, id, definition.status) do
      {source_type, caster_id} = CastConditions.caster_ref(caster)

      StatusInterpreter.apply_status(source_type, caster_id, :sc_stun,
        val1: level,
        caster_id: caster_id,
        source_type: source_type,
        duration: 10_000,
        no_rate_def: true
      )

      StatusInterpreter.remove_status(type, id, :sc_swoo)
      repeat_failure(caster)
    else
      cast_status(caster, target, level, definition)
    end
  end

  defp repeat_failure(%PlayerState{} = caster), do: {:failed, caster, :skill_failed}
  defp repeat_failure(caster), do: {:ok, caster}

  @doc "The element of the weapon endow a unit holds now, neutral without one."
  @spec endow_element(Ref.t()) :: atom()
  def endow_element({type, id}) do
    type
    |> ModifierCalculator.get_all_modifiers(id)
    |> DamageShared.endow_element() || :neutral
  end

  @doc """
  The ordinary cost with Kaina's cut: 3, 5 or 7 percent per Kaina level from
  base level 70, 80 or 90, off the SP every other modifier left.
  """
  @spec cost(PlayerState.t(), pos_integer(), Definition.t()) :: Cost.t()
  def cost(%PlayerState{stats: %{progression: progression}} = caster, level, definition) do
    sp = Cost.resolve_sp(caster, definition, level)
    rate = kaina_rate(progression.base_level) * Caster.Player.skill_level(caster, @kaina)

    Cost.from_definition(caster, definition, level, sp: sp - div(sp * rate, 100))
  end

  defp kaina_rate(base_level) when base_level >= 90, do: 7
  defp kaina_rate(base_level) when base_level >= 80, do: 5
  defp kaina_rate(base_level) when base_level >= 70, do: 3
  defp kaina_rate(_base_level), do: 0

  @doc """
  Whether a spell shows a miss on this target without taking effect. That comes
  before the monster rule and before anything the spell does to its caster.
  """
  @spec immune?(Active.caster(), Active.target()) :: boolean()
  def immune?(caster, target) do
    case caster |> Active.target_unit_ref(target) |> Combat.resolve_combatant() do
      {:ok, combatant} -> MagicDefense.full_immunity?(combatant)
      {:error, _gone} -> false
    end
  end

  @doc """
  Strikes a target the rule accepts with the definition's divisions and push.
  `opts` carries the spell's `:skill_ratio` and `:additional_effect`, as
  `Combat.execute_magic_attack/3` documents. A target immune to magic is missed
  instead, and loses the definition's status.
  """
  @spec cast(Active.caster(), Active.target(), pos_integer(), Definition.t(), keyword()) ::
          outcome()
  def cast(caster, target, level, definition, opts) do
    with {:ok, _dealer} <- strike(caster, target, level, definition, opts), do: {:ok, caster}
  end

  @doc """
  Casts like `cast/5`, then opens Esma Ready at level 7 for whoever dealt the
  spell, the reflector of a reflected one, unless it is open already.
  """
  @spec cast_and_grant(
          Active.caster(),
          Active.target(),
          pos_integer(),
          Definition.t(),
          keyword()
        ) :: outcome()
  def cast_and_grant(caster, target, level, definition, opts) do
    with {:ok, dealer} <- strike(caster, target, level, definition, opts) do
      grant_esma_ready(dealer, level)
      {:ok, caster}
    end
  end

  defp grant_esma_ready({type, id} = dealer, level) when level >= @granting_level do
    unless StatusStorage.has_status?(type, id, :sc_sma),
      do: SpiritLink.grant_esma_ready(dealer, level)
  end

  defp grant_esma_ready(_dealer, _level), do: :ok

  # Returns who dealt the spell, nil when it missed or was suppressed.
  defp strike(caster, target, level, definition, opts) do
    {type, id} = target_ref = Active.target_unit_ref(caster, target)

    if immune?(caster, target) do
      if definition.status, do: StatusInterpreter.remove_status(type, id, definition.status)
      with {:ok, _missed} <- attack(caster, target_ref, level, definition, opts), do: {:ok, nil}
    else
      with :ok <- gate(caster, target, level),
           {:ok, struck} <- attack(caster, target_ref, level, definition, opts),
           do: {:ok, dealer(CastConditions.caster_ref(caster), target_ref, struck)}
    end
  end

  defp dealer(_caster, _target, :suppressed), do: nil
  defp dealer(caster, target, caster), do: target
  defp dealer(caster, _target, _struck), do: caster

  defp attack(caster, target_ref, level, definition, opts) do
    Combat.execute_magic_attack(
      caster,
      target_ref,
      [
        skill_id: definition.id,
        skill_level: level,
        element: caster |> CastConditions.caster_ref() |> endow_element(),
        reflected_element: &endow_element/1,
        hit_divisions: Definition.hit_count_at_level(definition, level),
        base_distance: definition.knockback,
        skip_range: true
      ] ++ opts
    )
  end

  defp stun(%PlayerState{character_id: id}, level) do
    StatusInterpreter.apply_status(:player, id, :sc_stun,
      val1: level,
      caster_id: id,
      source_type: :player,
      duration: @stun_duration,
      no_rate_def: true,
      no_tick_def: true
    )
  end
end
