defmodule Aesir.ZoneServer.Mmo.StatusEffect.Defense do
  @moduledoc "Applies held physical defense changes in stat order, truncating at each step."

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry
  alias Aesir.ZoneServer.Mmo.StatusEntry

  @hard ~w(
    sc_berserk sc_eternalchaos sc_keeping sc_steelbody sc_defset sc_drumbattle sc_assumptio
    sc_incdefrate sc_stone sc_freeze sc_poison sc_dpoison sc_signumcrucis
    sc_concentration sc_ske sc_provoke sc_stripshield sc_fling
  )a
  @soft ~w(
    sc_berserk sc_eternalchaos sc_defset sc_sun_comfort sc_ska sc_angelus sc_concentration sc_poison sc_dpoison
    sc_ske sc_provoke sc_jointbeat sc_fling
  )a

  @ids Enum.uniq(@hard ++ @soft)

  @doc "Indexes just the statuses that modify physical defense."
  @spec index([StatusEntry.t()]) :: %{atom() => StatusEntry.t()}
  def index(entries),
    do: for(entry <- entries, entry.type in @ids, into: %{}, do: {entry.type, entry})

  @typedoc "Holder attributes used by an individual defense step."
  @type context :: %{unit_type: atom(), mode: GameMode.t(), vit: integer()}

  @doc "Applies one channel to its base. A status that sets the result bypasses later steps and caps."
  @spec calculate(:def | :def2, integer(), %{atom() => StatusEntry.t()}, context()) :: integer()
  def calculate(channel, base, entries, context) do
    order = if channel == :def, do: @hard, else: @soft

    entries =
      if Map.has_key?(entries, :sc_poison), do: Map.delete(entries, :sc_dpoison), else: entries

    fold(if(map_size(entries) == 0, do: [], else: order), channel, base, entries, context)
  end

  defp fold([], :def, value, _, %{mode: :pre_renewal}), do: min(max(value, -128), 127)
  defp fold([], :def2, value, _, %{mode: :pre_renewal}), do: min(max(value, 1), 32_767)
  defp fold([], _, value, _, _), do: min(max(value, -32_768), 32_767)

  defp fold([id | rest], channel, value, entries, context) do
    result =
      case entries do
        %{^id => entry} ->
          Registry.get_definition(id).module.defense_step(channel, entry, value, context)

        _ ->
          value
      end

    case result do
      {:set, final} -> final
      value -> fold(rest, channel, value, entries, context)
    end
  end
end
