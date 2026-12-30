defmodule Aesir.Commons.LoginCities do
  @moduledoc "Ordered fallback points used when a character's last map cannot accept logins."

  alias Aesir.Commons.GameMode

  @doc "Returns the fallback points in selection order for the given game mode."
  @spec points(GameMode.t()) :: [{String.t(), pos_integer(), pos_integer()}]
  def points(mode) do
    cities = [
      {"prontera", 116, 73},
      {"payon", 162, 58},
      {"geffen", 121, 37},
      {"aldebaran", 167, 112},
      {"morocc", 157, 45},
      {"comodo", 179, 152},
      {"veins", 204, 103},
      {"ayothaya", 218, 187},
      {"lighthalzen", 159, 95}
    ]

    case mode do
      :renewal -> cities ++ [{"mora", 57, 143}]
      :pre_renewal -> cities
    end
  end
end
