# Phoenix

Guardian's [plugs](plug-start.html) work in Phoenix routers and controllers without anything extra. The [tutorial](tutorial-start.html) builds a complete login for a Phoenix application. This guide covers what comes after it: LiveView, channels and tests, using the same `AuthMe` application.

## LiveView

A LiveView first renders over HTTP, where your router's pipelines run. It then connects over a websocket, where they don't. Check the token again when the LiveView mounts, using the one Guardian put in the session:

```elixir
# lib/auth_me_web/live_auth.ex

defmodule AuthMeWeb.LiveAuth do
  use AuthMeWeb, :verified_routes

  import Phoenix.Component
  import Phoenix.LiveView

  def on_mount(:ensure_authenticated, _params, session, socket) do
    with token when is_binary(token) <- session["guardian_default_token"],
         {:ok, user, _claims} <- AuthMe.Guardian.resource_from_token(token, %{"typ" => "access"}) do
      {:cont, assign(socket, :current_user, user)}
    else
      _ -> {:halt, redirect(socket, to: ~p"/login")}
    end
  end
end
```

`default` in the session key is Guardian's default `:key`. If you sign in with `key: :admin`, the token is under `"guardian_admin_token"`.

Use the hook in the router, together with the pipelines:

```elixir
scope "/", AuthMeWeb do
  pipe_through [:browser, :auth, :ensure_auth]

  live_session :authenticated, on_mount: {AuthMeWeb.LiveAuth, :ensure_authenticated} do
    live "/dashboard", DashboardLive
  end
end
```

LiveViews stay connected after a token expires or the user logs out. To end them sooner, [disconnect them](https://hexdocs.pm/phoenix_live_view/security-model.html#disconnecting-all-instances-of-a-live-user) when the user logs out.

## Channels

The [`guardian_phoenix`](https://hexdocs.pm/guardian_phoenix) package authenticates sockets:

```elixir
{:guardian_phoenix, "~> 2.0"}
```

```elixir
# lib/auth_me_web/channels/user_socket.ex

defmodule AuthMeWeb.UserSocket do
  use Phoenix.Socket

  channel "room:*", AuthMeWeb.RoomChannel

  @impl true
  def connect(%{"token" => token}, socket, _connect_info) do
    case Guardian.Phoenix.Socket.authenticate(socket, AuthMe.Guardian, token, %{"typ" => "access"}) do
      {:ok, socket} -> {:ok, socket}
      {:error, _reason} -> :error
    end
  end

  def connect(_params, _socket, _connect_info), do: :error

  @impl true
  def id(socket), do: "users:#{Guardian.Phoenix.Socket.current_resource(socket).id}"
end
```

In a channel, get the user with `Guardian.Phoenix.Socket.current_resource(socket)`.

The token has to reach your JavaScript, for example through a `data-` attribute. Issue one for this purpose with a short `ttl`, rather than exposing the one in the session.

## Tests

For browser requests, sign in to the test session:

```elixir
conn =
  conn
  |> Plug.Test.init_test_session(%{})
  |> AuthMe.Guardian.Plug.sign_in(user)

conn = get(conn, ~p"/protected")
assert html_response(conn, 200) =~ user.username
```

For an API, send the token in a header:

```elixir
{:ok, token, _claims} = AuthMe.Guardian.encode_and_sign(user)

conn =
  conn
  |> put_req_header("authorization", "Bearer " <> token)
  |> get(~p"/api/me")
```

For tests that drive a real browser, [`guardian_backdoor`](https://hexdocs.pm/guardian_backdoor) signs in through the URL so that each test can skip the login form. Only ever include it in the test environment.
