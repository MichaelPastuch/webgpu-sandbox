import { DEG_TO_RAD, HALF_PI } from "../constants";
import { Graphics } from "../graphics/graphics";
import { UserCamera } from "../graphics/userCamera";
import type { IGpu } from "../interface";
import type { Light } from "../lights/light";
import { OrbitLight } from "../lights/orbitLight";
import { Time, TimeManager } from "../time";
import { RollingAverage } from "../utils";
import { widget, widgetBox } from "./debug";
import { Input, Keybind } from "./input";

export class Engine {

	public static async create(canvas: HTMLCanvasElement, gpu: IGpu) {
		return new Engine(canvas, await Graphics.create(canvas, gpu));
	}

	// Record average engine time delta
	private readonly engineDeltaAvg = new RollingAverage(50);
	public get averageDelta() {
		return this.engineDeltaAvg.average;
	}
	private readonly frameScaleAvg = new RollingAverage(50);
	public get averageFrameScale() {
		return this.frameScaleAvg.average;
	}

	private readonly directionalLight: Light;
	private readonly orbitLights: OrbitLight[] = [];

	private constructor(
		private readonly canvas: HTMLCanvasElement,
		private readonly graphics: Graphics
	) {
		// Track mouse/keyboard on focus
		document.addEventListener("pointerlockchange", function () {
			if (document.pointerLockElement === canvas) {
				Input.enable();
			} else {
				Input.disable()
			}
		}, false);

		// Canvas pointer lock request
		canvas.addEventListener("click", async function () {
			if (document.pointerLockElement == null) {
				await canvas.requestPointerLock({
					unadjustedMovement: true
				});
			}
		});

		const initialWidth = canvas.width;
		const initialHeight = canvas.height;
		// Handle fullscreen toggle
		document.addEventListener("fullscreenchange", function () {
			if (document.fullscreenElement != null) {
				const { width, height } = window.screen;
				graphics.resize(width, height);
			} else {
				graphics.resize(initialWidth, initialHeight);
			}
		});

		// Can be updated by debug overlay
		this.directionalLight = this.graphics.createLight()
			// Position repurposed as direction
			.position(0.2, 0.8, -1)
			.color(0.15, 0.15, 0.15)
			.writeBuffer();
	}

	public run() {
		// Initialise graphics

		// Move camera with user input
		const userCamera = new UserCamera(
			this.graphics.camera,
			1, 1, -4,
			HALF_PI * 0.9, -HALF_PI * 0.8, 6
		);

		const directionalLights: Light[] = [
			this.directionalLight,
			// this.graphics.createLight()
			// 	.position(0.5, 0.5, -0.5)
			// 	.color(0.6, 0.3, 0)
			// 	.writeBuffer()
		];

		// Animate two orbital lights
		const firstLight = this.graphics.createLight();
		this.orbitLights.push(new OrbitLight(
			firstLight,
			-1, 0, -1,
			1, 3, 0
		));
		const secondLight = this.graphics.createLight()
			.color(1, 1, 0.6)
			.range(5);
		this.orbitLights.push(new OrbitLight(
			secondLight,
			1, 0, 1,
			-2, 1, Math.PI
		));

		const pointLights: Light[] = [
			firstLight,
			secondLight,
			// Static
			this.graphics.createLight()
				.position(6, 0.5, -6)
				.color(0.8, 0.2, 0.2)
				.range(12)
				.writeBuffer(),
			this.graphics.createLight()
				.position(-6, 0.5, 6)
				.color(0.2, 0.2, 0.8)
				.range(12)
				.writeBuffer()
		];

		let pause = false;
		// Update sim
		const tick = () => {
			TimeManager.engineUpdate = performance.now();
			this.engineDeltaAvg.update(TimeManager.engineDelta);

			// Advance physics
			userCamera.update();
			for (const orb of this.orbitLights) {
				orb.update();
			}

			// Enter fullscreen
			if (Input.key(Keybind.FULLSCREEN) && document.fullscreenElement == null) {
				this.canvas.requestFullscreen();
			}
			if (Input.key(Keybind.RESET)) {
				userCamera.set(
					0, 0, 0,
					HALF_PI, -HALF_PI, 0.5
				)
			}
			// Toggle pausing sim
			if (Input.key(Keybind.PAUSE)) {
				Input.clearKey(Keybind.PAUSE);
				pause = !pause;
				TimeManager.timeScale = pause ? 0 : TimeManager.DEFAULT_TIME_SCALE;
			}
		}

		// Render frame
		const frame = (time: number) => {
			TimeManager.frameUpdate = time;
			this.frameScaleAvg.update(Time.frameScale);

			// Extrapolate physics for frame
			userCamera.writeFrame();
			for (const orb of this.orbitLights) {
				orb.writeFrame();
			}

			// Draw results
			this.graphics.render(directionalLights, pointLights);

			// Await next browser frame
			requestAnimationFrame(frame);
		}

		// Start sim loop
		setInterval(tick, TimeManager.SIM_DURATION);
		TimeManager.engineUpdate = performance.now();
		// Start render loop
		requestAnimationFrame(frame);
	}

	public debugControls(mount: HTMLElement) {
		const camBox = widgetBox();

		// Enable FoV control
		camBox.append(widget({
			label: "Y Field of View",
			initialValue: 45, min: 15, max: 165,
			onChange: (newFov) => this.graphics.camera.updateFov(newFov * DEG_TO_RAD)
		}));

		// Enable ambient light control
		let brightness = 15;
		let redMul = 100;
		let greenMul = 100;
		let blueMul = 100;
		// 1 / 100 * 100
		const scalar = 0.0001;
		const updateAmbient = () => {
			this.directionalLight.color(
				redMul * brightness * scalar,
				greenMul * brightness * scalar,
				blueMul * brightness * scalar
			).writeBuffer();
		}
		updateAmbient();
		camBox.append(widget({
			label: "Brightness",
			initialValue: brightness, min: 0, max: 100,
			onChange: (newValue) => {
				brightness = newValue;
				updateAmbient();
			}
		}));
		camBox.append(widget({
			label: "Red %",
			initialValue: redMul, min: 0, max: 100,
			onChange: (newValue) => {
				redMul = newValue;
				updateAmbient();
			}
		}));
		camBox.append(widget({
			label: "Green %",
			initialValue: greenMul, min: 0, max: 100,
			onChange: (newValue) => {
				greenMul = newValue;
				updateAmbient();
			}
		}));
		camBox.append(widget({
			label: "Blue %",
			initialValue: blueMul, min: 0, max: 100,
			onChange: (newValue) => {
				blueMul = newValue;
				updateAmbient();
			}
		}));

		const globalHeading = document.createElement("h3");
		globalHeading.innerText = "Global";
		mount.append(globalHeading);
		mount.append(camBox);

		// Enable orbit light controls
		const lightBox = widgetBox();

		lightBox.append(widget({
			label: "Strength",
			initialValue: 10, min: 2, max: 50,
			onChange: (newRange) => this.orbitLights[0]?.light.range(newRange)
		}));
		lightBox.append(widget({
			label: "Orbit Radius",
			initialValue: 30, min: 0, max: 100,
			onChange: (newDistance) => this.orbitLights[0]?.updateDistance(0.1 * newDistance)
		}));
		lightBox.append(widget({
			label: "Angular Velocity",
			initialValue: 100, min: 0, max: 500,
			onChange: (newVelocity) => this.orbitLights[0]?.updateVelocity(0.01 * newVelocity)
		}));
		let lightR = 90;
		let lightG = 90;
		let lightB = 80;
		const lightScalar = 0.01;
		const updateLight = () => {
			this.orbitLights[0]?.light.color(
				lightR * lightScalar,
				lightG * lightScalar,
				lightB * lightScalar
			);
		}
		updateLight();
		lightBox.append(widget({
			label: "Red",
			initialValue: lightR, min: 0, max: 100,
			onChange: (red) => {
				lightR = red;
				updateLight();
			}
		}));
		lightBox.append(widget({
			label: "Green",
			initialValue: lightG, min: 0, max: 100,
			onChange: (green) => {
				lightG = green;
				updateLight();
			}
		}));
		lightBox.append(widget({
			label: "Blue",
			initialValue: lightB, min: 0, max: 100,
			onChange: (blue) => {
				lightB = blue;
				updateLight();
			}
		}));

		const lightHeading = document.createElement("h3");
		lightHeading.innerText = "Light";
		mount.append(lightHeading);
		mount.append(lightBox);
	}

}
