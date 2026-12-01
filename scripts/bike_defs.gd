class_name BikeDefs
## Selectable motorcycles: model normalisation, part names, finishes, rider contact points and
## performance. Contact points are in bike space (-Z forward, +X right, origin on the ground midway
## between the tyre contact patches) and were measured on each mesh from orthographic renders.
## Only the right-hand side is listed; the left side is mirrored.

const LIST := [
	{
		"id": "r1",
		"name": "Yamaha YZF-R1",
		"price": 0,
		"blurb": "Crossplane inline-4. The balanced all-rounder.",
		# performance
		"mass": 285.0, "power": 128000.0, "cda": 0.29, "redline": 14000.0, "idle": 1300.0,
		"gear_top": [41.0, 53.0, 62.0, 70.0, 77.5, 84.5], "max_lean": 54.0, "handling": 1.0,
		"audio_rpm": 1.0,
		# rider contact points
		"grip_in": Vector3(0.228, 0.959, -0.430), "grip_out": Vector3(0.348, 0.921, -0.363),
		"lever_in": Vector3(0.255, 0.948, -0.490), "lever_out": Vector3(0.368, 0.904, -0.471),
		"lever_pivot": Vector3(0.238, 0.952, -0.494),
		"peg": Vector3(0.245, 0.455, 0.340), "seat": Vector3(0.0, 0.925, 0.35),
		"mirror_cam": Vector3(0.0, 1.22, -0.25),
		# riding posture: R1 = aggressive superbike crouch
		"posture": {"crouch": 3.0, "elbow_out": 0.0, "reach": 0.0, "head": 0.0},
		"exhaust_mats": ["Muffler", "Muffler-Aluminum"],
		"disc_mats": ["Brake_Discs"],
	},
	{
		"id": "zx6r",
		"name": "Kawasaki Ninja ZX-6R",
		"price": 9000,
		"blurb": "Screaming 636 cc middleweight. Light and razor sharp.",
		"mass": 272.0, "power": 92000.0, "cda": 0.28, "redline": 16000.0, "idle": 1400.0,
		"gear_top": [37.0, 48.0, 56.0, 63.0, 69.0, 74.0], "max_lean": 56.0, "handling": 1.12,
		"audio_rpm": 1.12,
		"model": "res://assets/bikes/zx6r/Kawasaki.fbx",
		"rot_y": 180.0, "scale": 0.435, "offset": Vector3(0.0, -0.5435, -0.0055),
		"front_wheel": ["Front Wheel", "Front Rim", "Brakes", "Brakes Too"],
		"rear_wheel": ["Rear Wheel", "Rear Rim", "Rear Brakes", "Rear Brakes Too_", "Rear Main Brakes", "Cylinder"],
		"hide": ["Radiator"],
		"textures": "res://assets/bikes/zx6r/tex/",   # <Material>_albedo / _orm / _normal
		"paint_mats": ["Panels"], "paint_mode": "hue", "paint_hue": 0.33,
		"glass_meshes": ["Windshield", "Headlight Cover", "Taillight Cover"],
		"taillight_meshes": ["Taillight"],
		"headlight_meshes": ["Headlight", "Front Lights"],
		"mirror_meshes": ["Side Mirror"],
		"lever_meshes": ["Steering Wheel"],
		"lever_box_min": Vector3(0.165, 0.84, -0.50), "lever_box_max": Vector3(0.345, 0.91, -0.435),
		"grip_in": Vector3(0.200, 0.882, -0.430), "grip_out": Vector3(0.305, 0.850, -0.372),
		"lever_in": Vector3(0.190, 0.880, -0.475), "lever_out": Vector3(0.310, 0.860, -0.449),
		"lever_pivot": Vector3(0.170, 0.884, -0.478),
		"peg": Vector3(0.225, 0.37, 0.29), "seat": Vector3(0.0, 0.868, 0.37),
		"dash": {"decal_mesh": "Dashboard_001", "style": "zx6r"},
		# Named parts of this model for the steering assembly and the swingarm.
		"parts": {
			"steer_meshes": ["Front Transmission", "Steering Wheel", "Sterring Wheel Holder", "Sterring Wheel Holder_001",
				"Steerting Wheel Main Cyl", "Steering Wheel Plate", "Front Wing", "Front Wheel Holder", "Brake Pads",
				"Brake Holder?", "Cup?", "Key Hole", "Cube"],
			"swing_meshes": ["Rear Wheel Holder Left", "Rear Wheel Holder Right", "Rear Wheel Cover", "Chain", "Cube_001", "Plane_001"],
		},
		"mirror_cam": Vector3(0.0, 1.12, -0.25),
		# ZX-6R: compact supersport: deepest crouch, elbows tucked in, head low behind the screen
		"posture": {"crouch": 6.0, "elbow_out": -0.12, "reach": -0.03, "head": 3.0},
		"exhaust_meshes": ["Exhaust"],
		"disc_meshes": ["Brakes Too"],
	},
]

static func count() -> int:
	return LIST.size()

static func get_def(i: int) -> Dictionary:
	return LIST[clampi(i, 0, LIST.size() - 1)]

static func current() -> Dictionary:
	return get_def(Game.bike)
