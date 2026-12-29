defmodule Guardian.DBExchangeTest do
  use Guardian.DB.TestSupport.CaseTemplate

  defmodule Impl do
    use Guardian,
      otp_app: :guardian_db,
      issuer: "guardian_db",
      secret_key: String.duplicate("test", 16)

    def subject_for_token(id, _claims), do: {:ok, id}
    def resource_from_claims(%{"sub" => id}), do: {:ok, id}

    def after_encode_and_sign(resource, claims, token, _options) do
      with {:ok, _} <- Guardian.DB.after_encode_and_sign(resource, claims["typ"], claims, token) do
        {:ok, token}
      end
    end

    def on_verify(claims, token, _options) do
      with {:ok, _} <- Guardian.DB.on_verify(claims, token), do: {:ok, claims}
    end

    def on_exchange(old, new, _options), do: Guardian.DB.on_exchange(old, new)

    def on_revoke(claims, token, _options) do
      with {:ok, _} <- Guardian.DB.on_revoke(claims, token), do: {:ok, claims}
    end
  end

  setup do
    {:ok, refresh, _} = Impl.encode_and_sign("user:1", %{}, token_type: "refresh")
    {:ok, refresh: refresh}
  end

  test "a token obtained by an exchange can be verified and revoked", %{refresh: refresh} do
    assert {:ok, {^refresh, _}, {access, claims}} = Impl.exchange(refresh, "refresh", "access")

    assert get_token(claims["jti"])
    assert {:ok, ^claims} = Impl.decode_and_verify(access, %{"typ" => "access"})

    assert {:ok, _} = Impl.revoke(access)
    assert {:error, :token_not_found} = Impl.decode_and_verify(access)
  end

  test "the original token can be exchanged again", %{refresh: refresh} do
    assert {:ok, _, {first, _}} = Impl.exchange(refresh, "refresh", "access")
    assert {:ok, _, {second, _}} = Impl.exchange(refresh, "refresh", "access")

    assert {:ok, _} = Impl.decode_and_verify(first)
    assert {:ok, _} = Impl.decode_and_verify(second)
  end

  test "returns an error when the new token cannot be stored", %{refresh: refresh} do
    assert {:error, :token_storage_failure} =
             Guardian.DB.on_exchange({refresh, %{}}, {"token", %{"typ" => "access"}})
  end
end
