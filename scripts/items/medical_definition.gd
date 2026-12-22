class_name MedicalDefinition
extends Resource
## What a medical item does: stops one bleed of one kind after a while.

@export var treats: BleedingComponent.Severity = BleedingComponent.Severity.LIGHT
## How long using it takes.
@export_range(0.1, 30.0, 0.1, "suffix:s") var use_seconds: float = 3.0
