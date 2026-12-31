defmodule Aesir.ZoneServer.Gm.MonsterRequestTest do
  use ExUnit.Case, async: true
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Gm.MonsterRequest

  test "quoted display names take precedence over count and unquoted display forms" do
    for text <- [~s("Red  Cap" 1002 4), ~s(PORING "Red  Cap" 4)] do
      assert {:ok, {1002, "Red  Cap", 4, 4}} = MonsterRequest.parse(text, 100)
    end

    for text <- ["Red poring 0", "poring -2 Red", "poring 1Red"] do
      assert {:ok, {1002, "Red", 1, 3}} = MonsterRequest.parse(text, 100)
    end

    assert {:ok, {1002, "12345678901234567890123", 1, 3}} =
             MonsterRequest.parse("poring 1 123456789012345678901234", 100)

    assert {:error, :usage} = MonsterRequest.parse(" ", 100)

    for input <- ["1288", "Empelium"],
        do: assert({:error, :emperium} = MonsterRequest.parse(input, 100))

    for input <- ["99999", "3999", "Emperium"],
        do: assert({:error, :unknown} = MonsterRequest.parse(input, 100))
  end

  test "database and alternate names resolve without bypassing the slave filter" do
    for key <- ~w(Boa Snake),
        do: assert({:ok, {1025, "--ja--", 1, 3}} = MonsterRequest.parse(key, 100))

    assert {:ok, {1725, _, 1, 3}} = MonsterRequest.parse("r_poring", 100)
  end

  test "limit precedes radius and allocation" do
    assert {:ok, {1002, "--ja--", 100, 12}} =
             MonsterRequest.parse("1002 2147483647", Config.atcommand_spawn_quantity_limit())

    for {count, radius} <- [{8, 4}, {9, 5}, {121, 13}] do
      assert {:ok, {1002, "--ja--", ^count, ^radius}} = MonsterRequest.parse("pOrInG #{count}", 0)
    end
  end
end
