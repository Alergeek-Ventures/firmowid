// Cookie reading and writing shared by the telemetry modules. Analytics cookies are first-party,
// readable by the server, and Secure wherever the site runs over https.

export function readCookie(name) {
  const match = document.cookie.match(new RegExp("(^| )" + name + "=([^;]+)"));
  return match ? match[2] : null;
}

export function writeCookie(name, value, maxAgeDays) {
  const maxAge = maxAgeDays * 24 * 60 * 60;
  const secure = window.location.protocol === "https:" ? ";Secure" : "";
  document.cookie = name + "=" + value + ";path=/;max-age=" + maxAge + ";SameSite=Lax" + secure;
}

export function removeCookie(name) {
  writeCookie(name, "", 0);
}
