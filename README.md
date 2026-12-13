# MyApps-Resources

Provider-independent resource discovery for Dart. `GardenClient` translates Anime Garden responses and validates page links. `Release` maps episode ranges. The caller owns persistence and UI. No download engine.

## Adding a source

Implement `ResourceAdapter` in a separate library. Register a factory in `resourceSources` with a stable unique key and visible name. Each instance owns its transport and authentication. `identify` translates known URLs, `match` ranks aliases, `fetch` translates an opaque string binding and cursor into a page, and `pageLink` validates navigation even after cache restore. Score 100 means a confident match. Return null for the final cursor. Only public, non-secret cursors may be cached. Return normalized `Release` fields and keep credentials out of those fields. The host closes the adapter on source change.
