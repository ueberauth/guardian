defmodule Guardian.Phoenix.SocketTest do
  @moduledoc false
  use ExUnit.Case, async: true
  import Phoenix.ChannelTest

  alias Guardian.Phoenix.TestSupport.{MySocket, Impl, Endpoint}

  @resource %{id: "bobby"}
  @endpoint Endpoint

  setup do
    {:ok, token, claims} = Guardian.encode_and_sign(Impl, @resource)

    {:ok,
     socket: socket("user_id", %{some: :assign}),
     socket_mod: MySocket,
     impl: Impl,
     token: token,
     claims: claims}
  end

  test "signs in the user", ctx do
    assert {:ok, socket} = ctx.socket_mod.connect(%{"guardian_token" => ctx.token}, ctx.socket)
    assert Guardian.Phoenix.Socket.current_token(socket) == ctx.token
    assert Guardian.Phoenix.Socket.current_claims(socket) == ctx.claims
    assert Guardian.Phoenix.Socket.current_resource(socket) == @resource
  end

  # Guardian >= 2.4.1 only reads keys whose atoms already exist, so writes must
  # create them. A key no other code has used catches a write that does not.
  test "stores the token, claims and resource under a key that is new to the VM", ctx do
    key = "socket_test_#{System.unique_integer([:positive])}"

    assert {:ok, socket} =
             Guardian.Phoenix.Socket.authenticate(ctx.socket, ctx.impl, ctx.token, %{}, key: key)

    assert Guardian.Phoenix.Socket.current_token(socket, key) == ctx.token
    assert Guardian.Phoenix.Socket.current_claims(socket, key) == ctx.claims
    assert Guardian.Phoenix.Socket.current_resource(socket, key) == @resource
    assert Guardian.Phoenix.Socket.authenticated?(socket, key)
  end

  test "does not assign the user", ctx do
    assert :error = apply(ctx.socket_mod, :connect, [%{}, ctx.socket])
  end
end
