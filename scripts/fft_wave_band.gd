extends RefCounted

const GRAVITY := 9.81
const WIND_SPEED := 10.0
const SHORT_WAVE_DAMPING := 0.55

var textures: Array[ImageTexture]
var uv_scale: Vector2
var slope_variance: float

var _size: int
var _mask: int
var _samples_per_meter: float

var _angular_frequencies := PackedFloat64Array()
var _spectrum := PackedVector4Array()
var _roots := PackedVector2Array()
var _surface := PackedVector2Array()

var _texels := PackedFloat32Array()
var _image: Image

func _init(size: int, length: float, rms_height: float, short_waves: bool, seed_value: int) -> void:
	_size = size
	_mask = size - 1
	_samples_per_meter = size / length
	uv_scale = Vector2(1.0 / length, 0.5 / size)

	var count := size * size
	_angular_frequencies.resize(count)
	_spectrum.resize(count)
	_surface.resize(count)
	_texels.resize(count * 4)

	_image = Image.create_empty(size, size, false, Image.FORMAT_RGBAF)
	textures = [ImageTexture.create_from_image(_image), ImageTexture.create_from_image(_image)]

	_roots.resize(size >> 1)
	for index in _roots.size():
		_roots[index] = Vector2.from_angle(TAU * index / size)

	_build_spectrum(length, rms_height, short_waves, seed_value)

func _build_spectrum(length: float, rms_height: float, short_waves: bool, seed_value: int) -> void:
	var random := RandomNumberGenerator.new()
	random.seed = seed_value

	var initial := PackedVector2Array()
	initial.resize(_size * _size)
	var wind_direction := Vector2(1.0, 0.45).normalized()
	var wind_length := WIND_SPEED * WIND_SPEED / GRAVITY
	var energy := 0.0
	var slope_energy := 0.0

	var bit_reversed := PackedInt32Array()
	bit_reversed.resize(_size)
	for index in range(1, _size):
		bit_reversed[index] = (bit_reversed[index >> 1] >> 1) | ((index & 1) * (_size >> 1))

	for z in _size:
		var signed_z := z if z < _size >> 1 else z - _size
		for x in _size:
			var signed_x := x if x < _size >> 1 else x - _size
			var k := Vector2(signed_x, signed_z) * (TAU / length)
			var wave_number := k.length()
			if wave_number == 0.0 or x == _size >> 1 or z == _size >> 1:
				continue

			# Phillips spectrum with a directional wind and overlapping wavelength bands.
			var alignment := k.dot(wind_direction) / wave_number
			var directional_power := lerpf(0.06, 1.0, alignment * alignment)
			if alignment < 0.0:
				directional_power *= 0.15

			var wind_k := wind_length * wave_number
			var damping := SHORT_WAVE_DAMPING * wave_number
			var power := directional_power * exp(-1.0 / (wind_k * wind_k) - damping * damping)
			power /= pow(wave_number, 4.0)

			var short_weight := smoothstep(0.32, 0.64, wave_number)
			power *= short_weight if short_waves else 1.0 - short_weight

			var coefficient := Vector2(random.randfn(), random.randfn()) * sqrt(power)
			initial[z * _size + x] = coefficient
			var mode_energy := coefficient.length_squared()
			energy += mode_energy

			# Central differences scale each mode by sin(k * spacing) / spacing.
			var gradient_x := sin(TAU * signed_x / _size) * _samples_per_meter
			var gradient_z := sin(TAU * signed_z / _size) * _samples_per_meter
			slope_energy += mode_energy * (gradient_x * gradient_x + gradient_z * gradient_z)

	# The FFT sums Fourier amplitudes directly. Normalize their energy in meters.
	var amplitude := rms_height / sqrt(0.5 * energy)
	slope_variance = rms_height * rms_height * slope_energy / energy
	for z in _size:
		var signed_z := z if z < _size >> 1 else z - _size
		for x in _size:
			var signed_x := x if x < _size >> 1 else x - _size
			var wave_number := Vector2(signed_x, signed_z).length() * (TAU / length)
			var omega := sqrt(GRAVITY * wave_number)
			var index := bit_reversed[z] * _size + bit_reversed[x]
			var mirror := initial[(-z & _mask) * _size + (-x & _mask)]

			# Pack the Hermitian height and time-derivative spectra as H + i*dH/dt.
			# One inverse FFT then gives height in the real part and vertical speed in the imaginary part.
			var forward := initial[z * _size + x] * (0.5 * amplitude * (1.0 + omega))
			var backward := Vector2(mirror.x, -mirror.y) * (0.5 * amplitude * (1.0 - omega))
			_spectrum[index] = Vector4(
				forward.x + backward.x, forward.y - backward.y,
				forward.y + backward.y, backward.x - forward.x
			)
			_angular_frequencies[index] = omega

func update(elapsed: float, texture_index: int) -> void:
	for index in _surface.size():
		var phase := _angular_frequencies[index] * elapsed
		var cosine := cos(phase)
		var sine := sin(phase)
		var coefficient := _spectrum[index]
		_surface[index] = Vector2(
			coefficient.x * cosine + coefficient.y * sine,
			coefficient.z * cosine + coefficient.w * sine
		)

	_inverse_fft_axis(1, _size)
	_inverse_fft_axis(_size, 1)

	_upload_texture(textures[texture_index])

func _inverse_fft_axis(stride: int, line_stride: int) -> void:
	# The spectrum is already in bit-reversed order along both axes.
	var half_span := 1
	var root_step := _size >> 1

	while half_span < _size:
		var span := half_span << 1
		var offset := half_span * stride
		for line in _size:
			var line_start := line * line_stride
			for block in range(0, _size, span):
				var index := line_start + block * stride
				for step in half_span:
					var first := _surface[index]
					var second := _surface[index + offset]
					var root := _roots[step * root_step]
					var rotated := Vector2(
						second.x * root.x - second.y * root.y,
						second.x * root.y + second.y * root.x
					)

					_surface[index] = first + rotated
					_surface[index + offset] = first - rotated
					index += stride

		half_span = span
		root_step >>= 1

func _upload_texture(texture: ImageTexture) -> void:
	var gradient_scale := 0.5 * _samples_per_meter
	var curvature_scale := _samples_per_meter * _samples_per_meter
	for z in _size:
		var row := z * _size
		var previous_row := ((z - 1) & _mask) * _size
		var next_row := ((z + 1) & _mask) * _size
		for x in _size:
			var index := (row + x) * 4
			var height := _surface[row + x].x
			var left := _surface[row + ((x - 1) & _mask)].x
			var right := _surface[row + ((x + 1) & _mask)].x
			var near := _surface[previous_row + x].x
			var far := _surface[next_row + x].x
			_texels[index] = height
			_texels[index + 1] = (right - left) * gradient_scale
			_texels[index + 2] = (far - near) * gradient_scale
			# The negative Laplacian measures how strongly the horizontal flow converges.
			_texels[index + 3] = (4.0 * height - left - right - near - far) * curvature_scale

	_image.set_data(_size, _size, false, Image.FORMAT_RGBAF, _texels.to_byte_array())
	texture.update(_image)

## Returns height, vertical velocity and the height gradient in XZ.
func sample(world_xz: Vector2) -> Vector4:
	# Match the repeating texture's linear filtering and texel-center offset.
	var grid_position := world_xz * _samples_per_meter
	var corner := grid_position.floor()
	var fraction := grid_position - corner
	var x := int(corner.x) & _mask
	var next_x := (x + 1) & _mask
	var row := (int(corner.y) & _mask) * _size
	var next_row := ((int(corner.y) + 1) & _mask) * _size

	var near := _sample_texel(row + x).lerp(_sample_texel(row + next_x), fraction.x)
	var far := _sample_texel(next_row + x).lerp(_sample_texel(next_row + next_x), fraction.x)
	return near.lerp(far, fraction.y)

func _sample_texel(index: int) -> Vector4:
	var texel := index * 4
	return Vector4(_texels[texel], _surface[index].y, _texels[texel + 1], _texels[texel + 2])
