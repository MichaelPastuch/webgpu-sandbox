// Global bindings

struct Globals {
	frame: f32,
	random: f32,
	width: f32,
	height: f32
}
@group(0) @binding(0) var<uniform> globals: Globals;

struct View {
	view: mat4x4f,
	proj: mat4x4f,
	viewProj: mat4x4f,
	invProj: mat4x4f,
	normal: mat3x3f,
	position: vec3f,
	direction: vec3f
}
@group(1) @binding(0) var<uniform> view: View;

// Forward shaders and bindings

struct Model {
	transform: mat4x4f,
	normal: mat3x3f
}
@group(2) @binding(0) var<uniform> model: Model;

struct VertexOut {
	@builtin(position) fragment: vec4f,
	@location(0) position: vec4f,
	@location(1) normal: vec3f,
	@location(2) color: vec3f
}

fn rand(input: vec2f) -> f32 {
	return fract(sin(dot(input, vec2f(41.833, 97.9797))) * 159233.67567);
}

const noiseFract = 252.0 / 255.0;
const noiseScale = (1.0 - noiseFract) * 2.0;

// Scaled noise for given fragment xy position
fn noise(frag2d: vec2f) -> f32 {
	return noiseFract + noiseScale * rand(frag2d.xy * 0.67 * globals.random);
}

// Could also just use green
fn getLum(color: vec3f) -> f32 {
	return dot(color, vec3f(0.2126729, 0.7151522, 0.0721750));
}

@vertex
fn vertexShader(
	@location(0) position: vec3f,
	@location(1) normal: vec3f,
	@location(2) color: vec3f
) -> VertexOut {
	let modelPosition = vec4f(position, 1) * model.transform;
	return VertexOut(
		modelPosition * view.viewProj,
		modelPosition,
		(normal * model.normal) * view.normal,
		color
	);
}

struct FragmentOut {
	@location(0) normal: vec4f,
	@location(1) color: vec4f
}

// TODO Pack these values in the gBuffer?
const modelDiffuse = 1.0;
const modelSpecular = 1.0;
const modelShininess = 16.0;

@fragment
fn fragmentShader(
	@builtin(position) fragment: vec4f,
	@location(0) position: vec4f,
	@location(1) normal: vec3f,
	@location(2) color: vec3f
) -> FragmentOut {
	return FragmentOut(
		// TODO Better pack normal unit vector
		vec4f(normalize(normal * noise(vec2f(fragment.xy))), 1),
		// Pack luminance in alpha, or compute during post pass?
		vec4(color, getLum(color))
	);
}

// Deferred shaders and bindings

@group(2) @binding(0) var depthTexture: texture_depth_2d;
@group(2) @binding(1) var gNormal: texture_2d<f32>;
@group(2) @binding(2) var gColor: texture_2d<f32>;

struct Light {
	transform: mat4x4f,
	position: vec4f,
	viewPosition: vec4f,
	color: vec3f,
	attenuation: vec3f
}
@group(3) @binding(0) var<uniform> light: Light;

struct LightOut {
	@builtin(position) fragment: vec4f,
	@location(0) position: vec4f
}

@vertex
fn quadVertexShader(
	@location(0) position: vec3f
) -> LightOut {
	// Don't apply camera transform for full-screen quad
	let lightPosition = vec4f(position, 1);
	return LightOut(
		lightPosition,
		lightPosition
	);
}

@vertex
fn lightVertexShader(
	@location(0) position: vec3f
) -> LightOut {
	let lightPosition = vec4f(position, 1) * light.transform;
	return LightOut(
		// TODO apply camera transform
		lightPosition,
		lightPosition
	);
}

// Get surface position in view space from clip position and depth buffer
fn surfacePos(clipX: f32, clipY: f32, depth: f32) -> vec3f {
	let surfaceClipPos = vec4f(clipX, clipY, depth, 1);
	let invProjPos = surfaceClipPos * view.invProj;
	return invProjPos.xyz / invProjPos.w;
}

const attenDiscard = 2.0 / 255.0;
fn attenuation(distance: f32, factors: vec3f) -> f32 {
	let attenuation = 1.0 / (
		factors.x +
		factors.y * distance +
		factors.z * (distance * distance)
	);
	if (attenuation < attenDiscard) {
		discard;
	}
	return attenuation;
}

fn diffuse(lightDir: vec3f, surfaceNormal: vec3f) -> f32 {
	return max(dot(lightDir, surfaceNormal), 0.0);
}

// Blinn
fn specular(lightDir: vec3f, surfaceNormal: vec3f, viewDir: vec3f, shininess: f32) -> f32 {
	return pow(max(dot(normalize(lightDir + viewDir), surfaceNormal), 0.0), shininess);
}

@fragment
fn directionalLightFragment(
	@builtin(position) fragment: vec4f,
	@location(0) position: vec4f
) -> @location(0) vec4f {
	let tex = vec2u(fragment.xy);
	let depth = textureLoad(depthTexture, tex, 0);
	let surfacePos = surfacePos(position.x, position.y, depth);

	// TODO light direction in view space
	let lightDir = normalize(light.position.xyz);

	let surfaceNormal = textureLoad(gNormal, tex, 0).xyz;
	let light = (
		modelDiffuse * diffuse(lightDir, surfaceNormal) +
		modelSpecular * specular(lightDir, surfaceNormal, normalize(-surfacePos.xyz), modelShininess)
	) * light.color;
	return vec4(light * textureLoad(gColor, tex, 0).xyz, 1);
}

@fragment
fn pointLightFragment(
	@builtin(position) fragment: vec4f,
	@location(0) position: vec4f
) -> @location(0) vec4f {
	let tex = vec2u(fragment.xy);
	let depth = textureLoad(depthTexture, tex, 0);
	let surfacePos = surfacePos(position.x, position.y, depth);

	let lightVec = light.viewPosition.xyz - surfacePos.xyz;
	let distance = length(lightVec);
	let lightDir = lightVec / distance;

	let atten = attenuation(distance, light.attenuation);
	let surfaceNormal = textureLoad(gNormal, tex, 0).xyz;
	let light = atten * (
		modelDiffuse * diffuse(lightDir, surfaceNormal) +
		modelSpecular * specular(lightDir, surfaceNormal, normalize(-surfacePos.xyz), modelShininess)
	) * light.color;
	return vec4(light * textureLoad(gColor, tex, 0).xyz, 1);
}

// Post shaders and bindings

@group(1) @binding(0) var basicSampler: sampler;
@group(1) @binding(1) var colorTexture: texture_2d<f32>;
// gColor again
@group(1) @binding(2) var lumTexture: texture_2d<f32>;

// const gamma = 2.2;
const gamma = 1.4;
const gammaPow = vec3f(1.0 / gamma);
fn gammaCorrection(color: vec3f) -> vec3f {
	return pow(color, gammaPow);
}

fn vignette(clipX: f32, clipY: f32) -> f32 {
	return smoothstep(3.0, 1.0, clipX * clipX + clipY * clipY);
}

// Higher quality with lower thresholds
const fxaaRangeThreshold = 0.0833;
// const fxaaRangeThreshold = 0.0625;
const fxaaRelativeThreshold = 0.166;
// const fxaaRelativeThreshold = 0.125;

fn loadLum(tex: vec2u) -> f32 {
	// return textureLoad(lumTexture, tex, 0).w;
	// return sqrt(getLum(textureLoad(colorTexture, tex, 0).xyz));
	return getLum(textureLoad(colorTexture, tex, 0).xyz);
}

// Adjacent texels
struct Lum {
	m: f32, n: f32, e: f32, s: f32, w: f32,
	min: f32, max: f32, range: f32
}
fn sampleLum(color: vec3f, tex: vec2u) -> Lum {
	var lum = Lum(
		getLum(color),
		loadLum(vec2u(tex.x, tex.y + 1)),
		loadLum(vec2u(tex.x + 1, tex.y)),
		loadLum(vec2u(tex.x, tex.y - 1)),
		loadLum(vec2u(tex.x - 1, tex.y)),
		0, 0, 0
	);
	lum.min = min(lum.m, min(lum.n, min(lum.e, min(lum.s, lum.w))));
	lum.max = max(lum.m, max(lum.n, max(lum.e, max(lum.s, lum.w))));
	lum.range = lum.max - lum.min;
	return lum;
}

// Diagonal texels
struct LumDiag {
	ne: f32, se: f32, sw: f32, nw: f32
}
fn sampleLumDiag(tex: vec2u) -> LumDiag {
	return LumDiag(
		loadLum(vec2u(tex.x + 1, tex.y + 1)),
		loadLum(vec2u(tex.x - 1, tex.y + 1)),
		loadLum(vec2u(tex.x - 1, tex.y - 1)),
		loadLum(vec2u(tex.x + 1, tex.y - 1))
	);
}

// Prioritise adjacent fragments over diagonal fragments
fn subBlendFactor(adj: Lum, dia: LumDiag) -> f32 {
	let avg = (
		2 * (adj.n + adj.e + adj.s + adj.w)
		+ dia.ne + dia.se + dia.sw + dia.nw
	) / 12.0;
	let factor = smoothstep(0, 1, abs(avg - adj.m) / adj.range);
	return factor * factor;
}

struct Edge {
	horizontal: bool, positive: bool,
	gradient: f32, opposite: f32
}
fn horizontal(adj: Lum, dia: LumDiag) -> bool {
	let horizontal =
		2.0 * abs(adj.n + adj.s - 2.0 * adj.m) +
		abs(dia.ne + dia.se - 2.0 * adj.e) +
		abs(dia.nw + dia.sw - 2.0 * adj.w);
	let vertical =
		2.0 * abs(adj.e + adj.w - 2.0 * adj.m) +
		abs(dia.ne + dia.nw - 2.0 * adj.n) +
		abs(dia.se + dia.sw - 2.0 * adj.s);
	return horizontal >= vertical;
}
fn buildEdge(adj: Lum, dia: LumDiag) -> Edge {
	let isHorizontal = horizontal(adj, dia);
	var lumP: f32;
	var lumN: f32;
	if (isHorizontal) {
		lumP = adj.n;
		lumN = adj.s;
	} else {
		lumP = adj.e;
		lumN = adj.w;
	}
	let diffP = abs(lumP - adj.m);
	let diffN = abs(lumN - adj.m);
	if (diffP < diffN) {
		return Edge(isHorizontal, false, diffN, lumN);
	} else {
		return Edge(isHorizontal, true, diffP, lumP);
	}
}

// fn edgeBlendFactor(adj: Lum, dia: LumDiag, edge: Edge, tex: vec2u) -> f32 {
// 	return edge.gradient;
// }

// fn fxaaColor(tex: vec2u, texUv: vec2f) -> vec3f {
fn fxaaColor(tex: vec2u) -> vec3f {
	let color = textureLoad(colorTexture, tex, 0).xyz;
	let adj = sampleLum(color, tex);
	if (adj.range < max(fxaaRangeThreshold, adj.max * fxaaRelativeThreshold)) {
		// return vec3f(0, 0, 0);
		return color;
	}
	let dia = sampleLumDiag(tex);
	let edge = buildEdge(adj, dia);

	// 3.2 Edge Luma tracing
	// let edgeBf = edgeBlendFactor(adj, dia, edge, tex);
	// return vec3f(1, edgeBf, edgeBf);

	// Subpixel blend
	let subBf = subBlendFactor(adj, dia);
	var blendColor: vec3f;
	if (edge.horizontal) {
		if (edge.positive) {
			blendColor = textureLoad(colorTexture, vec2u(tex.x, tex.y + 1), 0).xyz;
		} else {
			blendColor = textureLoad(colorTexture, vec2u(tex.x, tex.y - 1), 0).xyz;
		}
	} else {
		if (edge.positive) {
			blendColor = textureLoad(colorTexture, vec2u(tex.x + 1, tex.y), 0).xyz;
		} else {
			blendColor = textureLoad(colorTexture, vec2u(tex.x - 1, tex.y), 0).xyz;
		}
	}

	return mix(color, blendColor, subBf);
	// return mix(color, blendColor, max(edgeBf, subBf));
}

@fragment
fn postFragment(
	@builtin(position) fragment: vec4f,
	@location(0) position: vec4f
) -> @location(0) vec4f {
	// Pixel coords
	let tex = vec2u(fragment.xy);
	// Texture uv coords
	// let texUv = vec2f(0.5 * (position.x + 1), -0.5 * (position.y - 1));

	let color = fxaaColor(tex);

	// let color = textureSample(colorTexture, basicSampler, texUv).xyz;

	// let color = textureLoad(colorTexture, tex, 0).xyz;
	return vec4(
		vignette(position.x, position.y) *
		noise(fragment.xy) *
		gammaCorrection(color),
		1
	);
}
