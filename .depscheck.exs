# The policy for Hex packages, the same as for npm packages (licenses:check in assets/package.json):
# permissive licences and weak copyleft. depscheck judges a dependency by the project's own licence, and
# an AGPL project may use every category it knows, so with mix.exs's licence it refuses nothing.
# "MIT" makes it refuse the GPL family and SSPL. It still passes a licence it does not know.
%{project_license: "MIT"}
