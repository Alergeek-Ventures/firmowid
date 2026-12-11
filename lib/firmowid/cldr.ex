defmodule Firmowid.Cldr do
  @moduledoc false
  use Cldr,
    otp_app: :firmowid,
    default_locale: :pl,
    locales: [:pl, :en, :uk],
    json_library: Jason,
    data_dir: "./priv/cldr",
    precompile_number_formats: ["¤¤#,##0.##", "#0.0000## ¤¤", "+#,##0%;-#,##0%"],
    providers: [Cldr.Number, Cldr.DateTime, Cldr.Calendar, Cldr.Territory]
end
