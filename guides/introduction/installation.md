# Installation

Add Guardian to your dependencies in `mix.exs`, then run `mix deps.get`:

```elixir
def deps do
  [
    {:guardian, "~> 2.6"}
  ]
end
```

Next:

1. Create an [implementation module](introduction-implementation.html), which tells Guardian how to turn your users into tokens and back.
2. Configure it. The settings depend on the type of token. For the default, see [JWT tokens](tokens-jwt-start.html).
3. Add it to your application with the [Plug](plug-start.html) or [Phoenix](phoenix-start.html) guide.

Plug and Phoenix are optional. Guardian's plugs are compiled only if your application depends on Plug, and Phoenix sockets are supported by the separate [`guardian_phoenix`](https://hexdocs.pm/guardian_phoenix) package.

To build a complete login from scratch, follow the [tutorial](tutorial-start.html).
