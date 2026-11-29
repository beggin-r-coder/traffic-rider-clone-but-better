extends Resource
class_name RidingConfig
## Tunable riding-dynamics parameters (edit res://config/riding_default.tres in the inspector).
## Units: SI (m, kg, s, N, rad unless named _deg). Per-bike values (power, mass, gearing,
## contact points) stay in BikeDefs; this file holds the physics, rider and camera tuning.

@export_group("Mass and geometry")
@export var rider_mass := 80.0                 ## kg (bike mass = BikeDefs mass - rider_mass)
@export var com_height := 0.62                 ## combined centre of mass height, m
@export var com_front_fraction := 0.52         ## static share of weight on the front wheel
@export var rider_com_height := 0.95           ## rider centre of mass height above ground, m

@export_group("Aerodynamics")
@export var air_density := 1.2                 ## kg/m^3
@export var cda_upright := 0.46                ## drag area sitting up, m^2
@export var cda_crouch := 0.36                 ## leaning forward
@export var cda_tuck := 0.27                   ## full tuck behind the screen

@export_group("Tyres")
@export var mu_front := 1.15                   ## peak friction coefficient, dry
@export var mu_rear := 1.1
@export var wet_grip := 0.72                   ## multiplier in the rain
@export var slip_softness := 0.18              ## how progressively the tyre saturates (0 = hard limit)
@export var brake_front_share := 0.72          ## brake command split front / rear

@export_group("Suspension (visual, load driven)")
@export var front_rate := 26000.0              ## N/m at the wheel
@export var rear_rate := 34000.0
@export var front_damping := 0.55              ## damping ratio
@export var rear_damping := 0.6
@export var front_travel := 0.11               ## m (max compression)
@export var rear_travel := 0.07

@export_group("Rider")
@export var hangoff_shift := 0.15              ## m pelvis lateral travel at full hang-off
@export var tuck_entry_time := 0.45            ## s of steady throttle before tucking
@export var tuck_speed := 34.0                 ## m/s where the tuck starts
@export var leg_dangle_min_speed := 25.0       ## m/s (90 km/h)
@export var leg_dangle_min_decel := 5.0        ## m/s^2 measured deceleration
@export var leg_dangle_cooldown := 3.0         ## s between dangles
@export var leg_dangle_frequency := 0.85       ## 0..1 chance when conditions are met (rider style)
@export var knee_scrape_height := 0.10         ## m knee-slider height above the road for contact

@export_group("Assists")
## 0 Assisted, 1 Advanced, 2 Simulation (same physics, different assist strength).
@export_enum("Assisted", "Advanced", "Simulation") var handling := 0

@export_group("Camera")
@export var camera_effects := 1.0              ## scales shake, FOV kicks and lean following (0..1)

static var _cfg: RidingConfig

static func get_config() -> RidingConfig:
	if _cfg == null:
		var path := "res://config/riding_default.tres"
		_cfg = load(path) if ResourceLoader.exists(path) else RidingConfig.new()
	return _cfg

## ABS / traction control / slide assist strength for the current preset (1 = full help).
func assist_strength() -> float:
	return [1.0, 0.55, 0.0][clampi(handling, 0, 2)]
