# Tests tagged :external call real third-party services. They are excluded by default, so the checks
# of a pull request and plain `mix test` skip them. Use `mix test --include external` to run them.
# Tag a test that needs no credentials (the KSeF test environment, the Sejm API) with
# `external: :keyless`: .github/workflows/external-services.yml runs those every week. The others
# (Stripe, GoCardless) run only locally, because this public repository's CI holds no keys for them.
#
# The waiting assertions of Phoenix.LiveViewTest (`render_async`, `assert_patch`,
# `assert_redirect`, `assert_push_event`) and `assert_receive` wait at most
# `assert_receive_timeout`, 100 ms by default. Pages that read their lists in async tasks take up
# to that long locally, and longer on a busy CI runner: with 2 s one test failed in 3 of 4 runs on a
# machine with half as many CPUs as scheduler threads and nothing else running, and in none of 4
# with 10 s. A passing test finishes as soon as the work does; only a failing one waits the whole
# limit. `refute_receive` and `refute_push_event` keep their own 100 ms.
#
# Every database test holds one of the 15 sandbox connections (config/test.exs) for its whole run,
# so more concurrent cases only queue for a connection. ExUnit's default of twice the cores grew to
# 64 on a 32-thread CI runner, and cases waiting longer than the 15 s checkout limit failed in setup.
ExUnit.configure(exclude: [:external], assert_receive_timeout: 10_000, max_cases: 16)
ExUnit.start()
Ecto.Adapters.SQL.Sandbox.mode(Firmowid.Repo, :manual)
