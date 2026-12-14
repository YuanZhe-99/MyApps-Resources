# MyApps-Resources

Provider-independent resource discovery and metadata aggregation for Dart. `GardenClient` translates Anime Garden responses, validates page links and exposes canonical BEP-9 magnet targets. `Release` extracts raw episode ranges (`parseEpisode`), maps continuous and explicit season-relative numbering (`SxxExx`, `第二季`, `Season 2`) via `mapEpisodes`, and `inferTeamOffsets` automatically detects post-premiere 1:1 fansub teams. The caller owns persistence and UI. No download engine.

## Adding a source

Implement `ResourceAdapter` in a separate library. Register a factory in `resourceSources` with a stable unique key and visible name. Each instance owns its transport and authentication. `identify` translates known URLs, `match` ranks aliases (score 100 means a confident automatic match), `search` queries the provider's catalog and releases for manual matching, `fetch` translates an opaque string binding and cursor into a page, `pageLink` validates public web navigation, and `downloadTarget` resolves Phase 2 magnet or direct HTTP media targets (`ResourceTargetKind`) without persisting sensitive tracker tokens. Return null for the final cursor. Only public, non-secret cursors may be cached. Return normalized `Release` fields and keep credentials out of those fields. The host closes the adapter on source change.

## Metadata and automatic work

`MetadataClient` accepts a user agent, script converters and custom metadata adapters. Each adapter searches and optionally recognizes URLs for direct refresh. `mergeResults` clusters high-confidence cross-source hits referring to the same anime into `MergedAnimeCandidate` entries without collapsing distinct seasons or dates. `FetchPlanner` ranks due jobs by missing fields and wait time. Persist its local ledger before requests to enforce rolling limits across restarts. Manual requests bypass this planner.
