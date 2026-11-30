defmodule Aesir.ZoneServer.Mmo.Skills.Sage.ElementField do
  @moduledoc """
  Shared placement and support shape for the Sage element fields.

  Volcano, Deluge and Violent Gale are the same tickless 7x7 field lasting 60 s
  per level with a different element, and Land Protector shares their one-per-
  caster exclusivity. The trio inherits the remaining duration of the field it
  replaces; a Land Protector placed over one takes over its remaining time, while
  an element field placed over a Land Protector gets a fresh duration. Renewal and
  pre-renewal agree.
  """
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.CastConditions
  alias Aesir.ZoneServer.Mmo.Skill.Ground
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Layout
  alias Aesir.ZoneServer.Mmo.Skill.Unit.LifecyclePolicy
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage

  @family :sage_element_field
  @layout_radius 3

  @doc "The exclusive family every element field belongs to."
  @spec family() :: atom()
  def family, do: @family

  @doc "The lifecycle policy shared by every member of the element-field family."
  @spec policy(boolean()) :: LifecyclePolicy.t()
  def policy(inherit_family_duration \\ false) do
    %LifecyclePolicy{
      exclusive_family: @family,
      inherit_family_duration: inherit_family_duration
    }
  end

  @doc """
  The trio's common placement: a tickless 7x7 field lasting `60 * level` seconds.

  `skill_db.yml` gives all three `Layout: 3` and `Interval: -1`; the interval is
  inert because the manager never schedules a tick for these groups (see
  `schedule/1`).
  """
  @spec placement(Ground.cell(), pos_integer()) :: Ground.placement()
  def placement(center, level) do
    %{
      cells: Layout.square(center, @layout_radius),
      state: %{},
      interval: 1_000,
      duration: 60_000 * level,
      path_check: true,
      lifecycle_policy: policy(true)
    }
  end

  @doc "Places a field, sparing its catalyst when the caster's oldest field can donate time."
  @spec cast(Active.caster(), atom(), Ground.cell(), pos_integer(), Active.cast_origin()) ::
          {:ok, Active.caster()} | {:ok, Active.caster(), :no_consume} | {:error, term()}
  def cast(caster, skill, cell, level, origin) do
    now = Manager.default_clock()
    keep_catalyst? = donor_active?(caster, now)

    case Unit.place(caster, skill, level, cell, origin: origin, cast_ended_at: now) do
      {:ok, _group} ->
        cast_result(caster, keep_catalyst?)

      {:error, reason} ->
        if Unit.paid_refusal?(reason),
          do: cast_result(caster, keep_catalyst?),
          else: {:error, reason}
    end
  end

  defp donor_active?(caster, now) do
    {type, id} = CastConditions.caster_ref(caster)

    type
    |> Storage.get_groups_by_caster(id)
    |> Enum.filter(&(&1.lifecycle_policy.exclusive_family == @family))
    |> Enum.min_by(&{&1.created_at, &1.group_id}, fn -> nil end)
    |> case do
      %Group{expires_at: expiry, lifecycle_policy: %{inherit_family_duration: true}} ->
        expiry > now

      _ ->
        false
    end
  end

  defp cast_result(caster, true), do: {:ok, caster, :no_consume}
  defp cast_result(caster, false), do: {:ok, caster}

  @doc "The trio's common field support: the matching status for every occupant."
  @spec support(atom(), pos_integer()) :: map()
  def support(status_type, level) do
    %{
      status_type: status_type,
      params: [level: level, val1: level],
      target?: fn _target -> true end
    }
  end
end
