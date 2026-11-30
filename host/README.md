# Host-side settings

Files copied onto the Core host (not the container) by `scripts/mercury-setup.sh`.

- `kate/lspclient/settings.json` → `~/.config/kate/lspclient/settings.json`.
  Kate runs on the host inside the Plasma session; the language servers are
  installed in the `mercury-dev` container (mise), so each server is started
  with `ssh dev <server>`. `~/Projects` is mounted at the same path in both,
  so the file paths Kate sends match. Open projects from `~/Projects`.
