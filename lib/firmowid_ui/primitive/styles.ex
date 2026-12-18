defmodule FirmowidUI.Primitive.Styles do
  @moduledoc """
  Variant styles several components share (`FirmowidUI.Utilities.ButtonStyles`): `shared/3`
  declares a variant with its values, default and the marker class its rules key on, and
  `FirmowidUI.Primitive.styles/2,3` gives its classes. A primitive takes it with
  `variant :size, from: ButtonStyles` and must carry the marker on its root; another control can
  carry the marker and the `data-*` attribute by hand.
  """

  alias FirmowidUI.Primitive

  defmacro __using__(_opts) do
    quote do
      import FirmowidUI.Primitive, only: [styles: 2, styles: 3]
      import FirmowidUI.Primitive.Styles, only: [shared: 3]

      Module.register_attribute(__MODULE__, :primitive_pending, accumulate: true)
      Module.register_attribute(__MODULE__, :primitive_shared, accumulate: true)
      Module.register_attribute(__MODULE__, :primitive_css, persist: true)
      @before_compile FirmowidUI.Primitive.Styles
    end
  end

  @doc "Declares a shared variant: its values, `default:` and the `marker:` class its rules key on."
  defmacro shared(name, values, opts) do
    values = Macro.expand(values, __CALLER__)
    default = Keyword.get(opts, :default)
    Primitive.check_values!(__CALLER__, __CALLER__.line, name, values, default)

    variant = %{
      name: name,
      values: values,
      default: default,
      marker: Keyword.fetch!(opts, :marker),
      unexported: []
    }

    quote do
      @primitive_shared unquote(Macro.escape(variant))
    end
  end

  defmacro __before_compile__(env) do
    variants =
      env.module
      |> Module.get_attribute(:primitive_shared)
      |> Enum.reverse()
      |> Map.new(&{&1.name, &1})

    styles =
      for {:styles, styles} <-
            env.module |> Module.get_attribute(:primitive_pending) |> Enum.reverse(),
          do: styles

    component = %{name: inspect(env.module), variants: Map.values(variants), styles: styles}

    Enum.each(styles, &Primitive.check_styles!(env, component, &1))

    css = "/* #{inspect(env.module)} */\n" <> Primitive.rules(styles, &variants[&1].marker)

    quote do
      @primitive_css unquote(css)

      @doc "A shared variant: its values, default and marker class (`variant name, from: __MODULE__`)."
      def __primitive_variant__(name), do: Map.fetch!(unquote(Macro.escape(variants)), name)
    end
  end
end
