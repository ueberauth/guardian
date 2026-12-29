defmodule Guardian.Token.JwtTest do
  @moduledoc false

  use ExUnit.Case, async: true

  defmodule Impl do
    @moduledoc false

    use Guardian,
      otp_app: :guardian,
      token_module: Guardian.Token.Jwt,
      issuer: "MyApp",
      verify_issuer: true,
      secret_key: "foo-de-fafa",
      allowed_algos: ["HS512", "ES512"],
      ttl: {4, :weeks},
      secret_fetcher: Guardian.Support.TokenModule.SecretFetcher,
      token_ttl: %{
        "access" => {1, :day},
        "refresh" => {2, :weeks}
      }

    def subject_for_token(%{id: id}, _claims), do: {:ok, "User:#{id}"}
    def resource_from_claims(%{"sub" => "User:" <> sub}), do: {:ok, %{id: sub}}

    def the_secret_yo, do: config(:secret_key)
    def the_secret_yo(val), do: val

    def verify_claims(claims, opts) do
      if Keyword.get(opts, :fail_owner_verify_claims) do
        {:error, Keyword.get(opts, :fail_owner_verify_claims)}
      else
        {:ok, claims}
      end
    end

    def build_claims(claims, _opts) do
      Map.put(claims, "from_owner", "here")
    end
  end

  setup do
    claims = %{
      "jti" => Guardian.UUID.generate(),
      "aud" => "MyApp",
      "typ" => "access",
      "exp" => Guardian.timestamp() + 10_000,
      "iat" => Guardian.timestamp(),
      "iss" => "MyApp",
      "sub" => "User:1",
      "something_else" => "foo"
    }

    algo = hd(__MODULE__.Impl.config(:allowed_algos))
    secret = __MODULE__.Impl.config(:secret_key)

    jose_jws = %{"alg" => algo}
    jose_jwk = %{"kty" => "oct", "k" => :base64.encode(secret)}

    sign_claims = fn claims ->
      {_, jwt} =
        jose_jwk
        |> JOSE.JWT.sign(jose_jws, claims)
        |> JOSE.JWS.compact()

      jwt
    end

    jwt = sign_claims.(claims)

    es512_jose_jwk = JOSE.JWK.generate_key({:ec, :secp521r1})
    es512_jose_jwk = JOSE.JWK.merge(es512_jose_jwk, %{"kid" => JOSE.JWK.thumbprint(es512_jose_jwk)})
    es512_jose_jws = JOSE.JWS.from_map(%{"alg" => "ES512"})

    es512_jose_jwt =
      es512_jose_jwk
      |> JOSE.JWT.sign(es512_jose_jws, claims)
      |> JOSE.JWS.compact()
      |> elem(1)

    {
      :ok,
      %{
        claims: claims,
        jwt: jwt,
        jose_jws: jose_jws,
        jose_jwk: jose_jwk,
        sign_claims: sign_claims,
        es512: %{
          jwk: es512_jose_jwk,
          jws: es512_jose_jws,
          jwt: es512_jose_jwt
        },
        impl: __MODULE__.Impl,
        token_mod: Guardian.Token.Jwt
      }
    }
  end

  describe "peek" do
    test "with a nil token", %{token_mod: mod} do
      assert mod.peek(Impl, nil) == nil
    end

    test "with a valid token", %{token_mod: mod, jwt: jwt, claims: claims} do
      result = mod.peek(Impl, jwt)

      assert result == %{
               headers: %{"typ" => "JWT"},
               claims: claims
             }
    end
  end

  describe "token_id" do
    test "it generates a UUID" do
      token1 = Guardian.Token.Jwt.token_id()
      token2 = Guardian.Token.Jwt.token_id()
      assert token1
      assert token2
      refute token1 == token2
    end
  end

  describe "create_token" do
    alias Guardian.Token.Jwt
    alias JOSE.JWK
    alias JOSE.JWT

    test "create a token plain token", ctx do
      secret = :secret_key |> ctx.impl.config() |> JWK.from_oct()
      {:ok, token} = Jwt.create_token(ctx.impl, ctx.claims)
      {true, jwt, _} = JWT.verify_strict(secret, ["HS512"], token)
      assert jwt.fields == ctx.claims
    end

    test "create a token with a custom secret %JOSE.JWK{} struct", ctx do
      secret = ctx.es512.jwk

      {:ok, token} = Jwt.create_token(ctx.impl, ctx.claims, secret: secret, allowed_algos: ["ES512"])

      {true, jwt, jws} = JWT.verify_strict(secret, ["ES512"], token)
      assert jws.fields["kid"] == secret.fields["kid"]
      assert jwt.fields == ctx.claims

      {:error, _reason} = JWT.verify_strict(ctx.impl.config(:secret_key), ["HS512"], token)
    end

    test "create a token with a custom secret map", ctx do
      secret = ctx.es512.jwk |> JWK.to_map() |> elem(1)

      {:ok, token} = Jwt.create_token(ctx.impl, ctx.claims, secret: secret, allowed_algos: ["ES512"])

      {true, jwt, _} = JWT.verify_strict(secret, ["ES512"], token)

      assert jwt.fields == ctx.claims
    end

    test "it creates a token with an {m, f, a}", ctx do
      the_secret = ctx.impl.config(:secret_key)
      secret = {ctx.impl, :the_secret_yo, [the_secret]}
      {:ok, token} = Jwt.create_token(ctx.impl, ctx.claims, secret: secret)
      jwk = JWK.from_oct(the_secret)
      {true, jwt, _} = JOSE.JWT.verify_strict(jwk, ["HS512"], token)

      assert jwt.fields == ctx.claims
    end

    test "a nil secret does not fall back to the configured secret_key", ctx do
      assert ctx.impl.config(:secret_key)
      assert {:error, :secret_not_found} == Jwt.create_token(ctx.impl, ctx.claims, secret: nil)
    end
  end

  describe "decode_token" do
    alias Guardian.Token.Jwt

    test "can verify a plain token", ctx do
      {:ok, claims} = Jwt.decode_token(ctx.impl, ctx.jwt)
      assert claims == ctx.claims
    end

    test "does not verify with a bad secret", ctx do
      {:error, :invalid_token} = Jwt.decode_token(ctx.impl, ctx.jwt, secret: "no")
    end

    test "it decodes the jwt with custom secret %JOSE.JWK{} struct", ctx do
      secret = ctx.es512.jwk
      result = Jwt.decode_token(ctx.impl, ctx.es512.jwt, secret: secret)
      assert {:ok, ctx.claims} == result
    end

    test "does not verify with a bad token format", ctx do
      secret = ctx.es512.jwk
      result = Jwt.decode_token(ctx.impl, "badtoken", secret: secret)
      assert {:error, :invalid_token} == result
    end

    test "it decodes the jwt with an {m, f, a}", ctx do
      the_secret = ctx.impl.config(:secret_key)
      secret = {ctx.impl, :the_secret_yo, [the_secret]}
      result = Jwt.decode_token(ctx.impl, ctx.jwt, secret: secret)
      assert {:ok, ctx.claims} == result
    end

    test "a nil secret does not fall back to the configured secret_key", ctx do
      assert ctx.impl.config(:secret_key)
      assert {:error, :secret_not_found} == Jwt.decode_token(ctx.impl, ctx.jwt, secret: nil)
    end

    test "an {m, f, a} resolving to nil does not fall back to the configured secret_key", ctx do
      secret = {ctx.impl, :the_secret_yo, [nil]}
      assert {:error, :secret_not_found} == Jwt.decode_token(ctx.impl, ctx.jwt, secret: secret)
    end

    test "an absent secret still falls back to the configured secret_key", ctx do
      assert {:ok, ctx.claims} == Jwt.decode_token(ctx.impl, ctx.jwt)
    end
  end

  describe "revoke" do
    test "rejects a token whose signature does not verify", ctx do
      forged =
        %{"kty" => "oct", "k" => :base64.encode("attacker-controlled-garbage-key")}
        |> JOSE.JWT.sign(ctx.jose_jws, ctx.claims)
        |> JOSE.JWS.compact()
        |> elem(1)

      assert {:error, :invalid_token} = Guardian.decode_and_verify(ctx.impl, forged, %{})
      assert {:error, :invalid_token} = Guardian.revoke(ctx.impl, forged, [])
    end

    test "revokes a legitimately signed token", ctx do
      assert {:ok, claims} = Guardian.revoke(ctx.impl, ctx.jwt, [])
      assert claims == ctx.claims
    end

    test "still revokes an expired but legitimately signed token", ctx do
      expired_claims = Map.put(ctx.claims, "exp", Guardian.timestamp() - 10_000)
      expired = ctx.sign_claims.(expired_claims)

      assert {:error, :token_expired} = Guardian.decode_and_verify(ctx.impl, expired, %{})
      assert {:ok, ^expired_claims} = Guardian.revoke(ctx.impl, expired, [])
    end
  end

  describe "build_claims" do
    alias Guardian.Token.Jwt

    @resource %{id: "bobby"}

    setup %{impl: impl} do
      {:ok, sub} = impl.subject_for_token(@resource, %{})
      {:ok, %{sub: sub}}
    end

    test "it adds some fields", ctx do
      {:ok, result} = Jwt.build_claims(ctx.impl, @resource, ctx.sub)

      assert result["jti"]
      assert result["iat"]
      assert result["iss"] == ctx.impl.config(:issuer)
      assert result["aud"] == ctx.impl.config(:issuer)
      assert result["typ"] == ctx.impl.default_token_type()
      assert result["sub"] == ctx.sub
    end

    test "it keeps other fields that have been added", ctx do
      assert {:ok, result} = Jwt.build_claims(ctx.impl, @resource, ctx.sub, %{my: "claim"})
      assert result["my"] == "claim"
    end

    test "sets the ttl when specified in seconds", ctx do
      assert {:ok, result} = Jwt.build_claims(ctx.impl, @resource, ctx.sub, %{}, ttl: {5, :seconds})

      diff = Guardian.timestamp() + 5 - result["exp"]
      assert diff <= 1
    end

    test "sets the ttl when specified in minutes", ctx do
      assert {:ok, result} = Jwt.build_claims(ctx.impl, @resource, ctx.sub, %{}, ttl: {1, :minute})

      diff = Guardian.timestamp() + 60 - result["exp"]
      assert diff <= 1

      assert {:ok, result} = Jwt.build_claims(ctx.impl, @resource, ctx.sub, %{}, ttl: {1, :minutes})

      diff = Guardian.timestamp() + 60 - result["exp"]
      assert diff <= 1
    end

    test "sets the ttl when specified in hours", ctx do
      assert {:ok, result} = Jwt.build_claims(ctx.impl, @resource, ctx.sub, %{}, ttl: {1, :hour})
      diff = Guardian.timestamp() + 60 * 60 - result["exp"]
      assert diff <= 1

      assert {:ok, result} = Jwt.build_claims(ctx.impl, @resource, ctx.sub, %{}, ttl: {1, :hours})
      diff = Guardian.timestamp() + 60 * 60 - result["exp"]
      assert diff <= 1
    end

    test "sets the ttl when specified in days", ctx do
      assert {:ok, result} = Jwt.build_claims(ctx.impl, @resource, ctx.sub, %{}, ttl: {1, :day})
      diff = Guardian.timestamp() + 24 * 60 * 60 - result["exp"]
      assert diff <= 1

      assert {:ok, result} = Jwt.build_claims(ctx.impl, @resource, ctx.sub, %{}, ttl: {1, :days})
      diff = Guardian.timestamp() + 24 * 60 * 60 - result["exp"]
      assert diff <= 1
    end

    test "sets the ttl when specified in weeks", ctx do
      assert {:ok, result} = Jwt.build_claims(ctx.impl, @resource, ctx.sub, %{}, ttl: {1, :week})
      diff = Guardian.timestamp() + 7 * 24 * 60 * 60 - result["exp"]
      assert diff <= 1

      assert {:ok, result} = Jwt.build_claims(ctx.impl, @resource, ctx.sub, %{}, ttl: {1, :weeks})
      diff = Guardian.timestamp() + 7 * 24 * 60 * 60 - result["exp"]
      assert diff <= 1
    end

    test "keeps the expiry when specified", ctx do
      time = Guardian.timestamp() + 26
      assert {:ok, result} = Jwt.build_claims(ctx.impl, @resource, ctx.sub, %{exp: time})
      assert result["exp"] == time
    end

    test "sets to the default for the token type", ctx do
      expected = Guardian.timestamp() + 24 * 60 * 60
      assert {:ok, result} = Jwt.build_claims(ctx.impl, @resource, ctx.sub, %{})
      diff = expected - result["exp"]
      assert diff <= 1

      expected = Guardian.timestamp() + 2 * 7 * 24 * 60 * 60

      assert {:ok, result} = Jwt.build_claims(ctx.impl, @resource, ctx.sub, %{}, token_type: "refresh")

      diff = expected - result["exp"]
      assert diff <= 1
      assert result["typ"] == "refresh"

      expected = Guardian.timestamp() + 4 * 7 * 24 * 60 * 60

      assert {:ok, result} = Jwt.build_claims(ctx.impl, @resource, ctx.sub, %{}, token_type: "other")

      diff = expected - result["exp"]
      assert result["typ"] == "other"
      assert diff <= 1
    end

    test "does not set auth_time by default", ctx do
      {:ok, result} = Jwt.build_claims(ctx.impl, @resource, ctx.sub, %{}, [])
      refute result["auth_time"]
    end

    test "sets auth_time when auth_time requested", ctx do
      {:ok, result} = Jwt.build_claims(ctx.impl, @resource, ctx.sub, %{}, auth_time: true)
      assert result["auth_time"]
    end

    test "sets auth_time when max_age specified", ctx do
      {:ok, result} = Jwt.build_claims(ctx.impl, @resource, ctx.sub, %{}, max_age: {1, :minute})
      assert result["auth_time"]
    end

    test "sets a new auth_time to iat", ctx do
      {:ok, result} = Jwt.build_claims(ctx.impl, @resource, ctx.sub, %{}, auth_time: true)
      assert result["auth_time"] === result["iat"]
    end

    test "keeps the auth_time when already specified", ctx do
      {:ok, result} = Jwt.build_claims(ctx.impl, @resource, ctx.sub, %{"auth_time" => 10}, [])
      assert result["auth_time"] === 10
    end

    test "does not set auth_time when auth_time is set to false", ctx do
      {:ok, result} = Jwt.build_claims(ctx.impl, @resource, ctx.sub, %{}, auth_time: false)
      refute result["auth_time"]
    end

    test "does not set auth_time when auth_time is set to false even if max_age set", ctx do
      {:ok, result} = Jwt.build_claims(ctx.impl, @resource, ctx.sub, %{}, auth_time: false, max_age: {1, :minute})
      refute result["auth_time"]
    end
  end

  describe "verify_claims" do
    alias Guardian.Token.Jwt

    setup do
      claims = %{
        "iss" => "MyApp",
        "iat" => Guardian.timestamp(),
        "nbf" => Guardian.timestamp() - 1,
        "exp" => Guardian.timestamp() + 5,
        "auth_time" => Guardian.timestamp() - 3
      }

      {:ok, %{claims: claims}}
    end

    test "it verifies using the owner module", ctx do
      assert {:error, :boo} = Jwt.verify_claims(ctx.impl, ctx.claims, fail_owner_verify_claims: :boo)
    end

    test "it is invalid when exp is too early", ctx do
      claims = Map.put(ctx.claims, "exp", Guardian.timestamp() - 1)
      assert {:error, :token_expired} = Jwt.verify_claims(ctx.impl, claims, [])
    end

    test "it is invalid when exp is a float and too early", ctx do
      claims = Map.put(ctx.claims, "exp", Guardian.timestamp() * 1.0 - 1)
      assert {:error, :token_expired} = Jwt.verify_claims(ctx.impl, claims, [])
    end

    test "it is invalid when exp is not numeric", ctx do
      claims = Map.put(ctx.claims, "exp", "tomorrow")
      assert {:error, :invalid_token} = Jwt.verify_claims(ctx.impl, claims, [])
    end

    test "it is invalid when nbf is too late", ctx do
      claims = Map.put(ctx.claims, "nbf", Guardian.timestamp() + 5)
      assert {:error, :token_not_yet_valid} = Jwt.verify_claims(ctx.impl, claims, [])
    end

    test "it is invalid when nbf is a float and too late", ctx do
      claims = Map.put(ctx.claims, "nbf", Guardian.timestamp() * 1.0 + 5)
      assert {:error, :token_not_yet_valid} = Jwt.verify_claims(ctx.impl, claims, [])
    end

    test "it is invalid when nbf is not numeric", ctx do
      claims = Map.put(ctx.claims, "nbf", "tomorrow")
      assert {:error, :invalid_token} = Jwt.verify_claims(ctx.impl, claims, [])
    end

    test "it is invalid when the issuer is not correct", ctx do
      claims = Map.put(ctx.claims, "iss", "someone-else")
      assert {:error, :invalid_issuer} = Jwt.verify_claims(ctx.impl, claims, [])
    end

    test "it verifies when the issuer is correct", ctx do
      claims = Map.put(ctx.claims, "iss", "MyApp")
      assert {:ok, ^claims} = Jwt.verify_claims(ctx.impl, claims, [])
    end

    test "it is invalid without an issuer when the issuer is verified", ctx do
      claims = Map.delete(ctx.claims, "iss")
      assert {:error, :invalid_issuer} = Jwt.verify_claims(ctx.impl, claims, [])
    end

    test "it is valid when all is good", ctx do
      claims = ctx.claims
      assert {:ok, ^claims} = Jwt.verify_claims(ctx.impl, claims, [])
    end

    test "it verifies when no max_age is specified", ctx do
      claims = ctx.claims
      assert {:ok, ^claims} = Jwt.verify_claims(ctx.impl, claims, [])
    end

    test "it verifies when max_age is specified and auth_time is not too old", ctx do
      claims = ctx.claims
      assert {:ok, ^claims} = Jwt.verify_claims(ctx.impl, claims, max_age: {3, :second})
      assert {:ok, ^claims} = Jwt.verify_claims(ctx.impl, claims, max_age: {4, :second})
    end

    test "it is invalid when max_age is specified and auth_time is too old", ctx do
      assert {:error, :token_expired} = Jwt.verify_claims(ctx.impl, ctx.claims, max_age: {1, :second})
      assert {:error, :token_expired} = Jwt.verify_claims(ctx.impl, ctx.claims, max_age: {2, :second})
    end

    test "it is invalid when auth_time is not numeric", ctx do
      claims = Map.put(ctx.claims, "auth_time", "yesterday")
      assert {:error, :invalid_token} = Jwt.verify_claims(ctx.impl, claims, max_age: {1, :hour})
    end
  end

  describe "refresh" do
    alias Guardian.Token.Jwt

    test "it refreshes the jwt exp", ctx do
      old_token = ctx.jwt
      old_claims = ctx.claims

      {:ok, {^old_token = old_t, ^old_claims = old_c}, {new_t, new_c}} = Jwt.refresh(ctx.impl, ctx.jwt, [])

      refute old_t == new_t
      assert new_c["sub"] == old_c["sub"]
      assert new_c["aud"] == old_c["aud"]

      refute new_c["jti"] == old_c["jti"]
      refute new_c["nbf"] == old_c["nbf"]
      refute new_c["exp"] == old_c["exp"]
    end

    test "it allows custom ttl", ctx do
      old_token = ctx.jwt
      old_claims = ctx.claims

      {:ok, {^old_token = old_t, ^old_claims = old_c}, {new_t, new_c}} =
        Jwt.refresh(ctx.impl, ctx.jwt, ttl: {30, :seconds})

      refute old_t == new_t

      assert new_c["sub"] == old_c["sub"]
      assert new_c["aud"] == old_c["aud"]

      refute new_c["jti"] == old_c["jti"]
      refute new_c["nbf"] == old_c["nbf"]
      refute new_c["exp"] == old_c["exp"]
      assert new_c["exp"] == new_c["iat"] + 30

      {:ok, {^new_t, ^new_c}, {very_new_t, very_new_c}} = Jwt.refresh(ctx.impl, new_t, ttl: {78, :seconds})

      refute new_t == very_new_t
      assert very_new_c["exp"] == very_new_c["iat"] + 78
    end

    test "it allows tokens without typ field when custom ttl", ctx do
      old_claims = Map.delete(ctx.claims, "typ")
      old_token = ctx.sign_claims.(old_claims)

      {:ok, {^old_token = old_t, ^old_claims}, {new_t, new_c}} = Jwt.refresh(ctx.impl, old_token, ttl: {30, :seconds})

      refute old_t == new_t
      assert new_c["exp"] == new_c["iat"] + 30
    end
  end

  describe "exchange" do
    alias Guardian.Token.Jwt

    test "it refreshes the jwt exp", ctx do
      old_token = ctx.jwt
      old_claims = ctx.claims

      {:ok, {^old_token = old_t, ^old_claims = old_c}, {new_t, new_c}} =
        Jwt.exchange(ctx.impl, ctx.jwt, old_claims["typ"], "refresh", [])

      refute old_t == new_t
      assert new_c["sub"] == old_c["sub"]
      assert new_c["aud"] == old_c["aud"]
      assert new_c["typ"] == "refresh"

      refute new_c["jti"] == old_c["jti"]
      refute new_c["nbf"] == old_c["nbf"]
      refute new_c["exp"] == old_c["exp"]
    end

    test "it allows custom ttl", ctx do
      old_token = ctx.jwt
      old_claims = ctx.claims

      {:ok, {^old_token = old_t, ^old_claims = old_c}, {new_t, new_c}} =
        Jwt.exchange(ctx.impl, ctx.jwt, old_claims["typ"], "refresh", ttl: {30, :seconds})

      refute old_t == new_t

      assert new_c["sub"] == old_c["sub"]
      assert new_c["aud"] == old_c["aud"]
      assert new_c["typ"] == "refresh"

      refute new_c["jti"] == old_c["jti"]
      refute new_c["nbf"] == old_c["nbf"]
      refute new_c["exp"] == old_c["exp"]
      assert new_c["exp"] == new_c["iat"] + 30

      {:ok, {^new_t, ^new_c}, {very_new_t, very_new_c}} =
        Jwt.exchange(ctx.impl, new_t, new_c["typ"], "other", ttl: {78, :seconds})

      refute new_t == very_new_t
      assert very_new_c["exp"] == very_new_c["iat"] + 78
      assert very_new_c["typ"] == "other"
    end
  end

  describe "with secret fetcher" do
    alias Guardian.Token.Jwt
    alias JOSE.JWK
    alias JOSE.JWT

    test "uses the custom secret fetcher", ctx do
      secret = "this_secret_yo"
      {:ok, token} = Jwt.create_token(ctx.impl, ctx.claims, fetched_secret: secret)
      jwt_secret = secret |> JWK.from_oct()
      {true, jwt, _} = JWT.verify_strict(jwt_secret, ["HS512"], token)
      assert jwt.fields == ctx.claims

      assert {:ok, _decoded_claims} = Jwt.decode_token(ctx.impl, token, fetched_secret: secret)

      assert {:error, :invalid_token} = Jwt.decode_token(ctx.impl, token, [])

      assert_received({:secret_fetcher, _headers})
    end
  end

  describe "with a secret fetcher that inherits the defaults" do
    defmodule InheritedFetcher do
      @moduledoc false
      use Guardian.Token.Jwt.SecretFetcher
    end

    defmodule InheritedImpl do
      @moduledoc false

      use Guardian,
        otp_app: :guardian,
        token_module: Guardian.Token.Jwt,
        secret_key: "inherited-secret-key",
        allowed_algos: ["HS512"],
        secret_fetcher: Guardian.Token.JwtTest.InheritedFetcher

      def subject_for_token(%{id: id}, _claims), do: {:ok, id}
      def resource_from_claims(%{"sub" => id}), do: {:ok, %{id: id}}
    end

    @resource %{id: "bobby"}

    setup do
      {:ok, token, _claims} = InheritedImpl.encode_and_sign(@resource)
      {:ok, %{token: token}}
    end

    test "falls back to the configured secret_key when :secret is absent", ctx do
      assert {:ok, _claims} = Guardian.decode_and_verify(InheritedImpl, ctx.token, %{})
    end

    test "fails closed on a nil :secret rather than falling back", ctx do
      assert {:error, :secret_not_found} =
               Guardian.decode_and_verify(InheritedImpl, ctx.token, %{}, secret: nil)

      assert {:error, :secret_not_found} =
               Guardian.encode_and_sign(InheritedImpl, @resource, %{}, secret: nil)
    end

    test "honours an explicit :secret", ctx do
      assert {:error, :invalid_token} =
               Guardian.decode_and_verify(InheritedImpl, ctx.token, %{}, secret: "another-key")
    end
  end

  describe "a missing secret through the public API" do
    @resource %{id: "1"}

    test "encode_and_sign reports it", ctx do
      assert {:error, :secret_not_found} = Guardian.encode_and_sign(ctx.impl, @resource, %{}, secret: nil)
    end

    test "decode_and_verify reports it", ctx do
      assert {:error, :secret_not_found} = Guardian.decode_and_verify(ctx.impl, ctx.jwt, %{}, secret: nil)
    end

    test "resource_from_token reports it", ctx do
      assert {:error, :secret_not_found} = Guardian.resource_from_token(ctx.impl, ctx.jwt, %{}, secret: nil)
    end

    test "revoke reports it", ctx do
      assert {:error, :secret_not_found} = Guardian.revoke(ctx.impl, ctx.jwt, secret: nil)
    end

    test "refresh reports it", ctx do
      assert {:error, :secret_not_found} = Guardian.refresh(ctx.impl, ctx.jwt, secret: nil)
    end

    test "exchange reports it", ctx do
      assert {:error, :secret_not_found} = Guardian.exchange(ctx.impl, ctx.jwt, "access", "refresh", secret: nil)
    end
  end

  describe "an empty secret" do
    test "is not used to sign or verify", ctx do
      {_, jwt} = "" |> JOSE.JWK.from_oct() |> JOSE.JWT.sign(%{"alg" => "HS512"}, ctx.claims) |> JOSE.JWS.compact()

      for secret <- ["", %{"kty" => "oct", "k" => ""}, JOSE.JWK.from_oct("")],
          opts <- [[secret: secret], [fetched_secret: secret]] do
        assert {:error, :secret_not_found} = Guardian.decode_and_verify(ctx.impl, jwt, %{}, opts)
        assert {:error, :secret_not_found} = Guardian.encode_and_sign(ctx.impl, %{id: "1"}, %{}, opts)
      end
    end
  end

  describe "a malformed token" do
    test "gives an error from peek and revoke instead of raising", ctx do
      encode = &Base.url_encode64(&1, padding: false)
      header = encode.(~s({"alg":"HS512"}))

      for jwt <- ["", "a", "a.b", "a.b.c", "..", encode.("x") <> ".e30.AA", header <> "." <> encode.("x") <> ".AA"] do
        assert ctx.impl.peek(jwt) == nil
        assert {:error, :invalid_token} = ctx.impl.revoke(jwt)
        assert {:error, :invalid_token} = ctx.impl.decode_and_verify(jwt)
      end

      # Readable without verification, but not acceptable to JOSE
      jwt = encode.(~s({"alg":"HS512","b64":"x"})) <> ".e30.AA"
      assert {:error, :invalid_token} = ctx.impl.revoke(jwt)
    end
  end
end
