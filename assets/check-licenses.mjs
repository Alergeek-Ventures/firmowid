// Fails when an npm package that ships with the application may not be used under the licences below.
// license-checker finds the packages, but its own --onlyAllow looks for an allowed name anywhere in
// the text: it passes "(MIT AND GPL-3.0-only)", because that contains "MIT".
import checker from "license-checker";
import satisfies from "spdx-satisfies";

const allowed = [
  "MIT",
  "Apache-2.0",
  "BSD-2-Clause",
  "BSD-3-Clause",
  "ISC",
  "0BSD",
  "CC0-1.0",
  "Unlicense",
  "BlueOak-1.0.0",
  "MPL-2.0",
];

// Packages whose package.json names no SPDX licence, with what license-checker reports for them
// (the star marks a guess from the licence file). Somebody has read their licence and allowed it.
const reviewed = {
  phoenix_html: "MIT*",
};

// Of several licences listed without AND or OR every one must be allowed, because the list does not
// say whether the user may choose.
function permitted(name, licenses) {
  if (reviewed[name] === licenses) return true;

  try {
    return [licenses].flat().every((license) => satisfies(license, allowed));
  } catch {
    return false; // not an SPDX expression
  }
}

const options = { start: import.meta.dirname, production: true, excludePrivatePackages: true };

checker.init(options, (error, packages) => {
  if (error) throw error;

  const found = Object.entries(packages);
  const refused = found.filter(([id, { licenses }]) => !permitted(id.slice(0, id.lastIndexOf("@")), licenses));

  if (refused.length > 0) {
    console.error("npm packages whose licence is not allowed:");
    for (const [id, { licenses }] of refused) console.error(`  ${id}: ${licenses}`);
    console.error("Use another package, or allow this licence in assets/check-licenses.mjs.");
    process.exit(1);
  }

  console.log(`The licences of ${found.length} npm packages are allowed.`);
});
