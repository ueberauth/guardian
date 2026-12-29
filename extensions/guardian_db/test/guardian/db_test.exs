defmodule Guardian.DBTest do
  use Guardian.DB.TestSupport.CaseTemplate
  alias Guardian.DB.Token

  setup do
    {:ok,
     %{
       claims: %{
         "jti" => "token-uuid",
         "typ" => "token",
         "aud" => "token",
         "sub" => "the_subject",
         "iss" => "the_issuer",
         "exp" => Guardian.timestamp() + 1_000_000_000
       }
     }}
  end

  test "after_encode_and_sign_in is successful", context do
    token = get_token()
    assert token == nil

    Guardian.DB.after_encode_and_sign(%{}, "token", context.claims, "The JWT")

    token = get_token()

    assert token != nil
    assert token.jti == "token-uuid"
    assert token.aud == "token"
    assert token.sub == "the_subject"
    assert token.iss == "the_issuer"
    assert token.exp == context.claims["exp"]
    assert token.claims == context.claims
  end

  test "on_verify with a record in the db", context do
    Token.create(context.claims, "The JWT")
    token = get_token()
    assert token != nil

    assert {:ok, {context.claims, "The JWT"}} == Guardian.DB.on_verify(context.claims, "The JWT")
  end

  test "on_verify without a record in the db", context do
    token = get_token()
    assert token == nil
    assert {:error, :token_not_found} == Guardian.DB.on_verify(context.claims, "The JWT")
  end

  test "on_refresh replaces the old token with the new one", context do
    old = {"The JWT 1", context.claims}
    new_claims = %{context.claims | "jti" => "token-uuid2"}
    Guardian.DB.after_encode_and_sign(%{}, "token", context.claims, "The JWT 1")

    assert {:ok, ^old, {"The JWT 2", ^new_claims}} =
             Guardian.DB.on_refresh(old, {"The JWT 2", new_claims})

    assert get_token() == nil
    assert get_token("token-uuid2")
  end

  test "on_refresh returns an error when the new token cannot be stored", context do
    Guardian.DB.after_encode_and_sign(%{}, "token", context.claims, "The JWT 1")

    assert {:error, :token_storage_failure} =
             Guardian.DB.on_refresh(
               {"The JWT 1", context.claims},
               {"The JWT 2", %{"typ" => "token"}}
             )
  end

  test "on_revoke without a record in the db", context do
    token = get_token()
    assert token == nil
    assert Guardian.DB.on_revoke(context.claims, "The JWT") == {:ok, {context.claims, "The JWT"}}
  end

  test "on_revoke with a record in the db", context do
    Token.create(context.claims, "The JWT")

    token = get_token()
    assert token != nil

    assert Guardian.DB.on_revoke(context.claims, "The JWT") == {:ok, {context.claims, "The JWT"}}

    token = get_token()
    assert token == nil
  end

  test "purge stale tokens" do
    Token.create(
      %{"jti" => "token1", "aud" => "token", "exp" => Guardian.timestamp() + 5000},
      "Token 1"
    )

    Token.create(
      %{"jti" => "token2", "aud" => "token", "exp" => Guardian.timestamp() - 5000},
      "Token 2"
    )

    Token.purge_expired_tokens()

    token1 = get_token("token1")
    token2 = get_token("token2")
    assert token1 != nil
    assert token2 == nil
  end

  test "revoke_all deletes all tokens of a sub" do
    sub = "the_subject"

    Token.create(
      %{"jti" => "token1", "aud" => "token", "exp" => Guardian.timestamp(), "sub" => sub},
      "Token 1"
    )

    Token.create(
      %{"jti" => "token2", "aud" => "token", "exp" => Guardian.timestamp(), "sub" => sub},
      "Token 2"
    )

    Token.create(
      %{"jti" => "token3", "aud" => "token", "exp" => Guardian.timestamp(), "sub" => sub},
      "Token 3"
    )

    assert Guardian.DB.revoke_all(sub) == {:ok, 3}
    assert Repo.all({"guardian_tokens", Token}) == []
  end
end
