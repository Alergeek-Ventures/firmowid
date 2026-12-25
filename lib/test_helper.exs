# Tests tagged :external require real third-party credentials (e.g. GoCardless).
# They are excluded by default so CI and plain `mix test` skip them.
# Use `mix test --include external` to run them.
#
# `render_async/2`, `assert_patch`, `assert_redirect` and `assert_receive` wait at most
# `assert_receive_timeout`, 100 ms by default. Pages that read their lists in async tasks take
# up to that long locally, and longer on a busy CI runner, so they get 2 s. A passing test
# finishes as soon as the work does; only a failing one waits the whole limit.
#
# Every database test holds one of the 15 sandbox connections (config/test.exs) for its whole run,
# so more concurrent cases only queue for a connection. ExUnit's default of twice the cores grew to
# 64 on a 32-thread CI runner, and cases waiting longer than the 15 s checkout limit failed in setup.
ExUnit.configure(exclude: [:external], assert_receive_timeout: 2_000, max_cases: 16)
ExUnit.start()
# Writes each test's query counts to the file QUERY_COUNTS_FILE names; does nothing when it is unset.
Firmowid.Test.Support.QueryCounter.start()
Ecto.Adapters.SQL.Sandbox.mode(Firmowid.Repo, :manual)
