defmodule Guardian.Token.VerifyTest do
  @moduledoc false

  use ExUnit.Case, async: true

  alias Guardian.Token.Verify

  defmodule Config do
    def config(:allowed_drift, _default), do: 0
  end

  describe "time_within_drift?/2" do
    test "returns false for a non-numeric time" do
      refute Verify.time_within_drift?(Config, "tomorrow")
    end
  end

  describe "test verify_literal_claims/3" do
    test "claims_to_check are nil" do
      claims = %{aud: "api_audience"}
      assert {:ok, ^claims} = Verify.verify_literal_claims(claims, nil, [])
    end

    test "token's claim value is a list" do
      to_check = %{aud: "api_audience1"}
      invalid_claims = %{aud: ["invalid_audience"]}
      valid_claims = %{aud: ["api_audience1", "another_irrelevant_audience"]}

      assert {:error, :aud} = Verify.verify_literal_claims(invalid_claims, to_check, [])
      assert {:ok, ^valid_claims} = Verify.verify_literal_claims(valid_claims, to_check, [])
    end

    test "both token's claim value and claims_to_check's value are lists" do
      to_check = %{aud: ["api_audience1", "api_audience2"]}
      invalid_claims = %{aud: ["api_audience1", "another_irrelevant_audience"]}
      valid_claims = %{aud: ["api_audience1", "api_audience2", "another_irrelevant_audience"]}

      assert {:error, :aud} = Verify.verify_literal_claims(invalid_claims, to_check, [])
      assert {:ok, ^valid_claims} = Verify.verify_literal_claims(valid_claims, to_check, [])
    end

    test "when claim's value isn't a list, it checks for equality" do
      to_check = %{aud: "api_audience1"}
      invalid_claims = %{aud: "another_invalid_audience"}
      valid_claims = %{aud: "api_audience1"}

      assert {:error, :aud} = Verify.verify_literal_claims(invalid_claims, to_check, [])
      assert {:ok, ^valid_claims} = Verify.verify_literal_claims(valid_claims, to_check, [])
    end

    test "token's claim didn't contain a claim" do
      to_check = %{aud: "api_audience1"}
      assert {:error, :aud} = Verify.verify_literal_claims(%{}, to_check, [])
    end
  end

  describe "a verify module that adds to the default checks" do
    defmodule Extended do
      @moduledoc false
      use Guardian.Token.Verify

      def verify_claims(mod, claims, opts) do
        with {:ok, claims} <- super(mod, claims, opts),
             do: Guardian.Token.Jwt.Verify.verify_claims(mod, claims, opts)
      end

      def verify_claim(_mod, "role", %{"role" => "banned"}, _opts), do: {:error, :banned}
      def verify_claim(_mod, _key, claims, _opts), do: {:ok, claims}
    end

    defmodule ExtendedImpl do
      @moduledoc false
      use Guardian,
        otp_app: :guardian,
        issuer: "MyApp",
        verify_issuer: true,
        secret_key: "secret",
        token_verify_module: Guardian.Token.VerifyTest.Extended

      def subject_for_token(id, _claims), do: {:ok, id}
      def resource_from_claims(%{"sub" => id}), do: {:ok, id}
    end

    test "keeps the default ones" do
      verify = &Guardian.Token.Jwt.verify_claims(ExtendedImpl, &1, [])

      assert {:ok, _} = verify.(%{"iss" => "MyApp"})
      assert {:error, :banned} = verify.(%{"iss" => "MyApp", "role" => "banned"})
      assert {:error, :token_expired} = verify.(%{"iss" => "MyApp", "exp" => 1})
      assert {:error, :invalid_issuer} = verify.(%{"role" => "member"})
    end
  end
end
