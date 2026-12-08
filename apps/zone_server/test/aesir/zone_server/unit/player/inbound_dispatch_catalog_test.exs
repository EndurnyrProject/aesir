defmodule Aesir.ZoneServer.Unit.Player.InboundDispatchCatalogTest do
  @moduledoc "Checks that declared inbound zone messages have a dedicated dispatch clause."
  use ExUnit.Case, async: true

  alias Aesir.Commons.Network.ProtoManifest
  alias Aesir.ZoneServer
  alias Aesir.ZoneServer.Unit.Player.Handlers.PacketHandler

  @allowed []

  test "every inbound zone message has a non-catch-all handler" do
    handled = message_heads(PacketHandler, 2) ++ message_heads(ZoneServer, 3)
    unhandled = Enum.sort(ProtoManifest.inbound(:zone) -- Enum.uniq(handled)) -- @allowed

    assert unhandled == [],
           "inbound zone messages without a dispatch clause: #{inspect(unhandled)}"
  end

  defp message_heads(module, arity) do
    {:ok, {^module, [abstract_code: {:raw_abstract_v1, forms}]}} =
      :beam_lib.chunks(:code.which(module), [:abstract_code])

    # Expanded struct patterns avoid depending on the source's alias or formatting style.
    for {:function, _, :handle_message, ^arity, clauses} <- forms,
        {:clause, _, [pattern | _], [], _} <- clauses,
        {:map_field_exact, _, {:atom, _, :__struct__}, {:atom, _, message}} <- map_fields(pattern),
        do: message
  end

  defp map_fields({:map, _, fields}), do: fields
  defp map_fields({:match, _, left, right}), do: map_fields(left) ++ map_fields(right)
  defp map_fields(_pattern), do: []
end
