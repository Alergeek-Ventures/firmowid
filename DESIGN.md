---
name: Firmowid
description: Application UI for running a small Polish company's invoices, money and team in one place.
colors:
  white: "#FFFFFF"
  black: "#000000"
  transparent: "transparent"
  grey-50: "#FAFAFA"
  grey-100: "#F5F5F5"
  grey-200: "#DDDDDD"
  grey-300: "#CCCCCC"
  grey-400: "#B5B5B5"
  grey-500: "#949494"
  grey-600: "#707070"
  grey-700: "#4E4E4E"
  grey-800: "#303030"
  grey-900: "#1A1A1A"
  grey-950: "#121212"
  rust-50: "#FEF9F7"
  rust-100: "#F0EAE6"
  rust-200: "#E6D7CE"
  rust-300: "#E9C3AC"
  rust-400: "#DEA785"
  rust-500: "#D28F67"
  rust-600: "#9C5D39"
  rust-700: "#8B3F13"
  rust-800: "#662905"
  rust-900: "#4E2005"
  rust-950: "#220900"
  teal-50: "#F6FBFB"
  teal-100: "#EDF5F5"
  teal-200: "#CEE6E6"
  teal-300: "#AEDEDE"
  teal-400: "#8BC9C9"
  teal-500: "#6AAAAA"
  teal-600: "#578383"
  teal-700: "#455E5E"
  teal-800: "#2F4343"
  teal-900: "#1D3232"
  teal-950: "#051515"
  moss-50: "#F6FCF5"
  moss-100: "#ECF5EB"
  moss-200: "#D0E6CE"
  moss-300: "#B9DDB5"
  moss-400: "#9ECD9B"
  moss-500: "#89BD85"
  moss-600: "#699166"
  moss-700: "#475E45"
  moss-800: "#2D432B"
  moss-900: "#142113"
  moss-950: "#0A1509"
  brick-50: "#FEF9F8"
  brick-100: "#FBF4F4"
  brick-200: "#E6CECE"
  brick-300: "#E5BDBD"
  brick-400: "#D69F9F"
  brick-500: "#C96E6E"
  brick-600: "#BB4A4A"
  brick-700: "#A22A2A"
  brick-800: "#891515"
  brick-900: "#610404"
  brick-950: "#2A0002"
typography:
  caps-sm:
    fontFamily: "Geist, ui-sans-serif, system-ui, sans-serif"
    fontSize: "11px"
    fontWeight: 500
    lineHeight: 1.6
  xs:
    fontFamily: "Geist, ui-sans-serif, system-ui, sans-serif"
    fontSize: "12px"
    fontWeight: 500
    lineHeight: 1.4
  sm:
    fontFamily: "Geist, ui-sans-serif, system-ui, sans-serif"
    fontSize: "14px"
    fontWeight: 400
    lineHeight: 1.5
  base:
    fontFamily: "Geist, ui-sans-serif, system-ui, sans-serif"
    fontSize: "16px"
    fontWeight: 400
    lineHeight: 1.25
  h5:
    fontFamily: "Geist, ui-sans-serif, system-ui, sans-serif"
    fontSize: "18px"
    fontWeight: 500
    lineHeight: 1.4
  lg:
    fontFamily: "Geist, ui-sans-serif, system-ui, sans-serif"
    fontSize: "20px"
    fontWeight: 600
    lineHeight: 1.4
  xl:
    fontFamily: "Geist, ui-sans-serif, system-ui, sans-serif"
    fontSize: "23px"
  "2xl":
    fontFamily: "Geist, ui-sans-serif, system-ui, sans-serif"
    fontSize: "27px"
    fontWeight: 600
    lineHeight: 1.25
  "3xl":
    fontFamily: "Geist, ui-sans-serif, system-ui, sans-serif"
    fontSize: "40px"
rounded:
  sm: "0.25rem"
  md: "0.25rem"
  lg: "0.25rem"
  xl: "0.25rem"
  2xl: "0.25rem"
components:
  button-primary-cost:
    backgroundColor: "{colors.rust-700}"
    textColor: "{colors.white}"
    rounded: "{rounded.sm}"
    padding: "6px 10px"
    height: "36px"
  button-primary-cost-hover:
    backgroundColor: "{colors.rust-800}"
  button-primary-sales:
    backgroundColor: "{colors.teal-700}"
    textColor: "{colors.white}"
    rounded: "{rounded.sm}"
    padding: "6px 10px"
    height: "36px"
  button-primary-sales-hover:
    backgroundColor: "{colors.teal-800}"
  button-secondary-cost:
    backgroundColor: "{colors.rust-200}"
    textColor: "{colors.rust-900}"
    rounded: "{rounded.sm}"
    padding: "6px 10px"
    height: "36px"
  button-secondary-sales:
    backgroundColor: "{colors.teal-200}"
    textColor: "{colors.teal-900}"
    rounded: "{rounded.sm}"
    padding: "6px 10px"
    height: "36px"
  button-neutral-special:
    backgroundColor: "{colors.black}"
    textColor: "{colors.white}"
    rounded: "{rounded.sm}"
    padding: "6px 10px"
    height: "36px"
  button-neutral-special-hover:
    backgroundColor: "{colors.grey-700}"
  button-neutral-tertiary:
    backgroundColor: "{colors.grey-700}"
    textColor: "{colors.white}"
    rounded: "{rounded.sm}"
    padding: "6px 10px"
    height: "36px"
  button-outline:
    backgroundColor: "{colors.white}"
    textColor: "{colors.grey-900}"
    rounded: "{rounded.sm}"
    padding: "6px 10px"
    height: "36px"
  button-outline-hover:
    backgroundColor: "{colors.grey-200}"
  button-destructive:
    backgroundColor: "{colors.brick-200}"
    textColor: "{colors.brick-700}"
    rounded: "{rounded.sm}"
    padding: "6px 10px"
    height: "36px"
  button-small:
    rounded: "{rounded.sm}"
    padding: "6px 8px"
    height: "30px"
    typography: "{typography.sm}"
  filter-chip:
    backgroundColor: "{colors.grey-100}"
    textColor: "{colors.grey-700}"
    rounded: "9999px"
    padding: "4px 8px"
    typography: "{typography.sm}"
  filter-chip-active:
    backgroundColor: "{colors.grey-700}"
    textColor: "{colors.white}"
  input-field:
    backgroundColor: "{colors.grey-50}"
    textColor: "{colors.grey-900}"
    rounded: "{rounded.sm}"
    padding: "6px 12px"
    typography: "{typography.base}"
  card:
    backgroundColor: "{colors.white}"
    rounded: "{rounded.sm}"
    padding: "24px"
  sidebar:
    backgroundColor: "{colors.black}"
    textColor: "{colors.white}"
    width: "256px"
  navbar:
    backgroundColor: "{colors.black}"
    textColor: "{colors.white}"
    height: "66px"
---
