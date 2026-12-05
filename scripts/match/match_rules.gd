class_name MatchRules
extends Resource
## Tunable server-side match values.

@export_range(2, 100) var maximum_players := 30
@export_range(1, 4) var team_size := 4
@export_range(0, 600) var countdown_seconds := 10
@export_range(60, 3600) var maximum_match_seconds := 1500
