defmodule Lunixi.IdentityArgumentsDigestTest do
  # Lunixi.Identity.Agents.arguments_digest/1. The vectors are a copy of
  # contracts/vectors/identity-arguments-digest.json of the SDK monorepo:
  # every Lunixi SDK must produce the same digests and refuse the same inputs.
  use ExUnit.Case, async: true
  alias Lunixi.Error
  alias Lunixi.Identity.{Agents, ArgumentsDigest}

  @vectors Jason.decode!(~S"""
           {
             "algorithm": "sha256 over canonical JSON (RFC 8785; integers only)",
             "vectors": [
               {
                 "name": "empty object",
                 "value": {},
                 "canonical": "{}",
                 "digest": "sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a"
               },
               {
                 "name": "key order",
                 "value": {
                   "b": 1,
                   "a": "x"
                 },
                 "canonical": "{\"a\":\"x\",\"b\":1}",
                 "digest": "sha256:cdab067e9f3beb32d1252cfd63e492592fecbf591b0d08cadb24bb17f3864246"
               },
               {
                 "name": "payment tool call",
                 "value": {
                   "amount": "12500",
                   "currency": "TRY",
                   "recipient": {
                     "iban": "TR000000000000000000000001",
                     "name": "Örnek Alıcı"
                   },
                   "note": null,
                   "instant": true
                 },
                 "canonical": "{\"amount\":\"12500\",\"currency\":\"TRY\",\"instant\":true,\"note\":null,\"recipient\":{\"iban\":\"TR000000000000000000000001\",\"name\":\"Örnek Alıcı\"}}",
                 "digest": "sha256:f75a53b46eb6bfa9075d76a10ba6f7133bcb3ea78245c51e2bf54eedc8ef17e0"
               },
               {
                 "name": "nested arrays",
                 "value": {
                   "items": [
                     {
                       "sku": "A-1",
                       "qty": 2
                     },
                     {
                       "sku": "B-2",
                       "qty": 1
                     }
                   ],
                   "tags": [],
                   "meta": {}
                 },
                 "canonical": "{\"items\":[{\"qty\":2,\"sku\":\"A-1\"},{\"qty\":1,\"sku\":\"B-2\"}],\"meta\":{},\"tags\":[]}",
                 "digest": "sha256:aad0f65baa5ccd7250d86d074ab6467ddb07f72ff4a586eee419d2d02bd87c30"
               },
               {
                 "name": "string escapes",
                 "value": {
                   "text": "line1\nline2\t\"quoted\" back\\slash \u000f ",
                   "slash": "a/b"
                 },
                 "canonical": "{\"slash\":\"a/b\",\"text\":\"line1\\nline2\\t\\\"quoted\\\" back\\\\slash \\u000f \"}",
                 "digest": "sha256:ec832a4fd8b1bc627c9a0a494bf65b3d501ac3355a0f64897dee5e6b36dceb56"
               },
               {
                 "name": "non-ascii text",
                 "value": {
                   "city": "İstanbul",
                   "price": "€ 10",
                   "emoji": "😀"
                 },
                 "canonical": "{\"city\":\"İstanbul\",\"emoji\":\"😀\",\"price\":\"€ 10\"}",
                 "digest": "sha256:4a12cd50eea36c830062e3eeea565ff53cfdd241e9d8ab0cb416ee5d70d4348b"
               },
               {
                 "name": "utf16 key order",
                 "value": {
                   "דּ": 1,
                   "😀": 2,
                   "z": 3,
                   "é": 4,
                   "A": 5
                 },
                 "canonical": "{\"A\":5,\"z\":3,\"é\":4,\"😀\":2,\"דּ\":1}",
                 "digest": "sha256:cfe52c2abea67e10dbb735856d53b4e8780cc54c4aedcbfa010383f083380b95"
               },
               {
                 "name": "integers",
                 "value": {
                   "zero": 0,
                   "negative": -42,
                   "max": 9007199254740991,
                   "min": -9007199254740991
                 },
                 "canonical": "{\"max\":9007199254740991,\"min\":-9007199254740991,\"negative\":-42,\"zero\":0}",
                 "digest": "sha256:b91682325dc74686709e11ae286a14fb749aad1f0bd5a8867ed8e1dae798d9b9"
               },
               {
                 "name": "booleans and null",
                 "value": {
                   "a": true,
                   "b": false,
                   "c": null
                 },
                 "canonical": "{\"a\":true,\"b\":false,\"c\":null}",
                 "digest": "sha256:58ea9f23c715c4f8fee078efd41139485403f053775482d58b6f4f454b34ecf0"
               },
               {
                 "name": "top-level array",
                 "value": [
                   1,
                   "two",
                   {
                     "three": 3
                   }
                 ],
                 "canonical": "[1,\"two\",{\"three\":3}]",
                 "digest": "sha256:5638683081b5aceda62f960bcb919a2c773077b6fdcb2e434beba64c36d0f8d9"
               }
             ],
             "rejected": [
               {
                 "name": "fraction",
                 "json": "{\"amount\":12.5}"
               },
               {
                 "name": "exponent fraction",
                 "json": "{\"rate\":1e-7}"
               },
               {
                 "name": "beyond safe integer",
                 "json": "{\"n\":9007199254740993}"
               }
             ]
           }
           """)

  defp atom_keys(value) when is_map(value),
    do: Map.new(value, fn {key, entry} -> {String.to_atom(key), atom_keys(entry)} end)

  defp atom_keys(value) when is_list(value), do: Enum.map(value, &atom_keys/1)
  defp atom_keys(value), do: value

  test "every vector matches" do
    assert @vectors["vectors"] != []

    for vector <- @vectors["vectors"] do
      assert ArgumentsDigest.canonical(vector["value"]) == {:ok, vector["canonical"]},
             vector["name"]

      assert Agents.arguments_digest(vector["value"]) == {:ok, vector["digest"]}, vector["name"]

      assert Agents.arguments_digest(atom_keys(vector["value"])) == {:ok, vector["digest"]},
             "#{vector["name"]} with atom keys"
    end
  end

  test "every rejected input fails" do
    assert @vectors["rejected"] != []

    for rejected <- @vectors["rejected"] do
      assert {:error, %Error{kind: :invalid, code: "IDENTITY_ARGUMENTS_DIGEST_NUMBER"} = error} =
               Agents.arguments_digest(Jason.decode!(rejected["json"])),
             rejected["name"]

      refute inspect(error) =~ "12.5"
    end
  end

  # Whole-valued numbers are integers whatever their type (the "equivalent"
  # section of the shared vector file).
  test "whole-valued numbers are integers" do
    value = Jason.decode!(~S({"n":1.0,"m":-0.0,"k":1e3}))
    assert ArgumentsDigest.canonical(value) == {:ok, ~S({"k":1000,"m":0,"n":1})}

    assert Agents.arguments_digest(value) ==
             {:ok, "sha256:32bf1dbb47e6334a2af3d7753a9e73ecd26c7982d79969fb9fe220fa19854427"}

    assert ArgumentsDigest.canonical(-0.0) == {:ok, "0"}
  end

  test "Elixir values" do
    {:ok, expected} =
      Agents.arguments_digest(
        Jason.decode!(~S({"amount":"12500","count":2,"ok":true,"note":null,"tags":["a"]}))
      )

    assert expected =~ ~r/\Asha256:[0-9a-f]{64}\z/

    assert {:ok, ^expected} =
             Agents.arguments_digest(%{
               amount: "12500",
               count: 2,
               ok: true,
               note: nil,
               tags: [:a]
             })

    assert {:ok, ^expected} =
             Agents.arguments_digest(%{
               "amount" => "12500",
               count: 2.0,
               ok: true,
               note: nil,
               tags: ["a"]
             })

    # <, >, & and U+2028 / U+007F stay raw; other control characters are \u00xx.
    assert ArgumentsDigest.canonical(%{q: "<a&b>\u2028\u007f"}) ==
             {:ok, ~s({"q":"<a&b>\u2028\u007f"})}

    assert ArgumentsDigest.canonical("\u0001\u001f") == {:ok, ~S("\u0001\u001f")}
  end

  test "refused values" do
    for {value, code} <- [
          {12.5, "IDENTITY_ARGUMENTS_DIGEST_NUMBER"},
          {9_007_199_254_740_992, "IDENTITY_ARGUMENTS_DIGEST_NUMBER"},
          {%{amount: -9_007_199_254_740_992}, "IDENTITY_ARGUMENTS_DIGEST_NUMBER"},
          {[amount: "1"], "IDENTITY_ARGUMENTS_DIGEST_VALUE"},
          {{"a", 1}, "IDENTITY_ARGUMENTS_DIGEST_VALUE"},
          {~U[2026-12-08 00:00:00Z], "IDENTITY_ARGUMENTS_DIGEST_VALUE"},
          {self(), "IDENTITY_ARGUMENTS_DIGEST_VALUE"},
          {%{1 => "a"}, "IDENTITY_ARGUMENTS_DIGEST_VALUE"},
          {%{"a" => 1, a: 2}, "IDENTITY_ARGUMENTS_DIGEST_VALUE"},
          {<<0xFF>>, "IDENTITY_ARGUMENTS_DIGEST_VALUE"},
          {[1 | 2], "IDENTITY_ARGUMENTS_DIGEST_VALUE"}
        ] do
      assert {:error, %Error{kind: :invalid, code: ^code}} = Agents.arguments_digest(value),
             inspect(value)
    end
  end
end
