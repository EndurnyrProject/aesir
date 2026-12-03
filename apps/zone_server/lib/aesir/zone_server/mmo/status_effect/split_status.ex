defmodule Aesir.ZoneServer.Mmo.StatusEffect.SplitStatus do
  @moduledoc """
  Scripts naming a reference status that Aesir splits into variants.

  The reference keeps some statuses as one status told apart by a value
  (Gospel's chant and slow, Basilica's caster and occupant); Aesir gives each
  variant its own id, every one naming the reference status as its
  `:reference_status`. A script still names the reference status, so starting
  it starts the variant the reference's values select, and ending it ends
  whichever variant is held. Any other status passes through unchanged.

  A script cannot end a status that survives both buff clearing and forced
  ends (`:no_clear_buff` with the `:no_forced_end` flag).
  """

  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry

  @doc """
  The status and params a script start of `status` on `holder_id` applies: the
  selected variant, in its own value layout, for a split reference status;
  `status` and `params` unchanged otherwise. `:none` when no variant takes the
  params, which a complete family never leaves.
  """
  @spec script_start(atom(), integer(), keyword()) :: {:ok, atom(), keyword()} | :none
  def script_start(status, holder_id, params) do
    case variants(status) do
      [] -> {:ok, status, params}
      variants -> Enum.find_value(variants, :none, &select(&1, holder_id, params))
    end
  end

  @doc """
  The statuses a script naming `status` ends: every variant of a split
  reference status, `status` alone otherwise.
  """
  @spec members(atom()) :: [atom()]
  def members(status) do
    case variants(status) do
      [] -> [status]
      variants -> variants
    end
  end

  @doc """
  The statuses a script's `sc_end` of `status` ends: `members/1` without the
  ones a script cannot end.
  """
  @spec script_end(atom()) :: [atom()]
  def script_end(status), do: status |> members() |> Enum.filter(&script_endable?/1)

  defp variants(status), do: status |> Registry.split_variants() |> Enum.sort()

  defp script_endable?(status) do
    case Registry.get_definition(status) do
      %{no_clear_buff: true, flags: flags} -> :no_forced_end not in flags
      _ -> true
    end
  end

  defp select(variant, holder_id, params) do
    case Registry.get_definition(variant).module.script_variant(holder_id, params) do
      {:ok, variant_params} -> {:ok, variant, variant_params}
      :other -> nil
    end
  end
end
