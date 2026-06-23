import { useEffect, useRef } from "react";
import * as THREE from "three";
import { OrbitControls } from "three/examples/jsm/controls/OrbitControls.js";
import { categoryMap } from "./data";
import type { AppSettings, BuildingView, CategoryId, CityState } from "./types";

interface CityScene3DProps {
  city: CityState;
  settings: AppSettings;
  selectedBuildingId: string | null;
  onSelectBuilding: (id: string) => void;
}

type SceneRefs = {
  animationId: number;
  cleanup: () => void;
};

type AnimatedVehicle = {
  group: THREE.Group;
  phase: number;
  speed: number;
  route: THREE.Vector3[];
};

type AnimatedCitizen = {
  group: THREE.Group;
  origin: THREE.Vector3;
  phase: number;
};

const WORLD_SIZE = 72;
const BUILDING_LAYER = 2;

export function CityScene3D({ city, settings, selectedBuildingId, onSelectBuilding }: CityScene3DProps) {
  const hostRef = useRef<HTMLDivElement | null>(null);
  const sceneRef = useRef<SceneRefs | null>(null);
  const onSelectRef = useRef(onSelectBuilding);

  onSelectRef.current = onSelectBuilding;

  useEffect(() => {
    const host = hostRef.current;
    if (!host) return;

    sceneRef.current?.cleanup();
    const scene = new THREE.Scene();
    const theme = resolveTheme(settings.theme);
    const isNight = resolveIsNight(settings.theme);
    scene.background = new THREE.Color(theme.sky);
    scene.fog = new THREE.Fog(theme.sky, 60, 150);

    const camera = new THREE.PerspectiveCamera(43, 1, 0.1, 240);
    camera.position.set(44, 35, 48);
    camera.lookAt(0, 0, 0);

    const renderer = new THREE.WebGLRenderer({ antialias: true, powerPreference: "high-performance" });
    renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
    renderer.shadowMap.enabled = true;
    renderer.shadowMap.type = THREE.PCFSoftShadowMap;
    renderer.outputColorSpace = THREE.SRGBColorSpace;
    renderer.toneMapping = THREE.ACESFilmicToneMapping;
    renderer.toneMappingExposure = isNight ? 1.28 : 1.05;
    renderer.domElement.className = "city-scene-canvas";
    renderer.domElement.dataset.testid = "city-scene-canvas";
    host.appendChild(renderer.domElement);

    const controls = new OrbitControls(camera, renderer.domElement);
    controls.enableDamping = true;
    controls.dampingFactor = 0.08;
    controls.minDistance = 28;
    controls.maxDistance = 88;
    controls.maxPolarAngle = Math.PI * 0.47;
    controls.target.set(0, 0, 0);

    addLights(scene, theme, isNight);
    addGround(scene, theme);
    addRoadNetwork(scene, theme);
    addCityHall(scene, selectedBuildingId === "city-hall");

    const clickable: THREE.Object3D[] = [];
    const animatedVehicles: AnimatedVehicle[] = [];
    const citizens: AnimatedCitizen[] = [];

    city.buildings.forEach((building, index) => {
      const group = createDistrict(building, selectedBuildingId === building.id, theme, isNight, index);
      group.traverse((object) => {
        object.layers.enable(BUILDING_LAYER);
        object.userData.buildingId = building.id;
        clickable.push(object);
      });
      scene.add(group);
    });

    addParksAndTrees(scene, city);
    addVehicles(scene, animatedVehicles, city);
    addCitizens(scene, citizens, city);
    addSeasonalDetails(scene, settings.theme);

    const raycaster = new THREE.Raycaster();
    const pointer = new THREE.Vector2();

    const resize = () => {
      const rect = host.getBoundingClientRect();
      const width = Math.max(rect.width, 320);
      const height = Math.max(rect.height, 320);
      camera.aspect = width / height;
      camera.updateProjectionMatrix();
      renderer.setSize(width, height, false);
    };

    const resizeObserver = new ResizeObserver(resize);
    resizeObserver.observe(host);
    resize();

    const handlePointerDown = (event: PointerEvent) => {
      const rect = renderer.domElement.getBoundingClientRect();
      pointer.x = ((event.clientX - rect.left) / rect.width) * 2 - 1;
      pointer.y = -((event.clientY - rect.top) / rect.height) * 2 + 1;
      raycaster.setFromCamera(pointer, camera);
      const hit = raycaster.intersectObjects(clickable, true).find((item) => item.object.userData.buildingId);
      if (hit?.object.userData.buildingId) {
        onSelectRef.current(hit.object.userData.buildingId);
      }
    };

    const handlePointerMove = (event: PointerEvent) => {
      const rect = renderer.domElement.getBoundingClientRect();
      pointer.x = ((event.clientX - rect.left) / rect.width) * 2 - 1;
      pointer.y = -((event.clientY - rect.top) / rect.height) * 2 + 1;
      raycaster.setFromCamera(pointer, camera);
      const hit = raycaster.intersectObjects(clickable, true).find((item) => item.object.userData.buildingId);
      renderer.domElement.style.cursor = hit ? "pointer" : "grab";
    };

    renderer.domElement.addEventListener("pointerdown", handlePointerDown);
    renderer.domElement.addEventListener("pointermove", handlePointerMove);

    const clock = new THREE.Clock();
    const animate = () => {
      const elapsed = clock.getElapsedTime();
      controls.update();
      animateVehicles(animatedVehicles, elapsed);
      animateCitizens(citizens, elapsed);
      scene.traverse((object) => {
        if (object.userData.floatPhase !== undefined) {
          object.position.y = object.userData.baseY + Math.sin(elapsed * 1.6 + object.userData.floatPhase) * 0.16;
        }
      });
      renderer.render(scene, camera);
      sceneRef.current!.animationId = requestAnimationFrame(animate);
    };

    sceneRef.current = {
      animationId: requestAnimationFrame(animate),
      cleanup: () => {
        cancelAnimationFrame(sceneRef.current?.animationId ?? 0);
        renderer.domElement.removeEventListener("pointerdown", handlePointerDown);
        renderer.domElement.removeEventListener("pointermove", handlePointerMove);
        resizeObserver.disconnect();
        controls.dispose();
        disposeScene(scene);
        renderer.dispose();
        renderer.domElement.remove();
      },
    };

    return () => sceneRef.current?.cleanup();
  }, [city, settings.theme, selectedBuildingId]);

  return (
    <div className="city-scene3d" ref={hostRef} aria-label="3Dで描画された現在の街" />
  );
}

function createDistrict(building: BuildingView, selected: boolean, theme: ThemePalette, isNight: boolean, index: number): THREE.Group {
  const category = categoryMap[building.categoryId];
  const group = new THREE.Group();
  group.name = building.name;
  const base = categoryPosition(building.categoryId);
  group.position.copy(base);

  const footprint = 4.8 + building.level * 0.5;
  const plaza = roundedBox(footprint + 2.1, 0.16, footprint + 2.1, 0.08, material(theme.pavement, 0.76, 0.28));
  plaza.position.y = 0.08;
  plaza.receiveShadow = true;
  group.add(plaza);

  const clusterCount = Math.max(2, Math.min(7, building.level + Math.ceil(building.relatedCount / 2) + 1));
  for (let i = 0; i < clusterCount; i += 1) {
    const offset = districtOffset(i, clusterCount);
    const height = buildingHeight(building, i);
    const width = 1.55 + ((i + building.level) % 3) * 0.42;
    const depth = 1.45 + ((i + index) % 3) * 0.38;
    const block = createCategoryBuilding(building.categoryId, width, height, depth, selected && i === 0, isNight, i);
    block.position.set(offset.x, height / 2 + 0.16, offset.z);
    block.rotation.y = ((i % 4) - 1.5) * 0.08;
    group.add(block);
  }

  addDistrictDetails(group, building.categoryId, building.level, isNight);

  if (selected) {
    const ring = new THREE.Mesh(
      new THREE.TorusGeometry(footprint * 0.72, 0.08, 12, 96),
      new THREE.MeshStandardMaterial({ color: category.color, emissive: category.color, emissiveIntensity: 0.24 }),
    );
    ring.rotation.x = Math.PI / 2;
    ring.position.y = 0.25;
    ring.userData.floatPhase = index;
    ring.userData.baseY = 0.25;
    group.add(ring);

    const beam = new THREE.Mesh(
      new THREE.CylinderGeometry(0.08, 0.22, 8, 24, 1, true),
      new THREE.MeshBasicMaterial({ color: category.accent, transparent: true, opacity: 0.18, depthWrite: false }),
    );
    beam.position.y = 4.2;
    group.add(beam);
  }

  return group;
}

function createCategoryBuilding(
  categoryId: CategoryId,
  width: number,
  height: number,
  depth: number,
  selected: boolean,
  isNight: boolean,
  variant: number,
): THREE.Group {
  const category = categoryMap[categoryId];
  const group = new THREE.Group();
  const baseColor = new THREE.Color(category.color);
  const accentColor = new THREE.Color(category.accent);
  const wallColor = baseColor.clone().lerp(new THREE.Color("#f1eee4"), 0.42);
  const main = roundedBox(width, height, depth, 0.07, material(wallColor.getHex(), 0.55, 0.42));
  main.castShadow = true;
  main.receiveShadow = true;
  group.add(main);

  const roofHeight = categoryId === "education" || categoryId === "housing" || categoryId === "daily" ? 0.55 : 0.28;
  const roof = roofMesh(width + 0.26, roofHeight, depth + 0.26, accentColor.getHex(), categoryId);
  roof.position.y = height / 2 + roofHeight * 0.35;
  roof.castShadow = true;
  group.add(roof);

  addWindows(group, width, height, depth, isNight, accentColor.getHex());

  if (selected) {
    const outline = new THREE.Mesh(
      new THREE.BoxGeometry(width + 0.24, height + 0.24, depth + 0.24),
      new THREE.MeshBasicMaterial({ color: category.color, transparent: true, opacity: 0.16, wireframe: true }),
    );
    group.add(outline);
  }

  if (categoryId === "transport") addStationDetails(group, width, height, depth);
  if (categoryId === "education") addLibraryDetails(group, width, height, depth);
  if (categoryId === "food" || categoryId === "cafe") addShopDetails(group, width, depth, categoryId, variant);
  if (categoryId === "entertainment") addTheaterDetails(group, width, height, depth, isNight);
  if (categoryId === "subscription") addDigitalTower(group, height, isNight);
  if (categoryId === "medical") addMedicalCross(group, width, height, depth, isNight);
  if (categoryId === "travel") addHotelSign(group, width, height, depth, isNight);
  if (categoryId === "gift") addGiftAwning(group, width, depth);
  if (categoryId === "beauty" || categoryId === "fashion") addRetailFront(group, width, height, depth);

  return group;
}

function addLights(scene: THREE.Scene, theme: ThemePalette, isNight: boolean) {
  scene.add(new THREE.HemisphereLight(theme.sky, theme.ground, isNight ? 1.15 : 1.65));

  const sun = new THREE.DirectionalLight(theme.sun, isNight ? 1.4 : 3.1);
  sun.position.set(-26, 42, 30);
  sun.castShadow = true;
  sun.shadow.mapSize.set(2048, 2048);
  sun.shadow.camera.left = -62;
  sun.shadow.camera.right = 62;
  sun.shadow.camera.top = 62;
  sun.shadow.camera.bottom = -62;
  scene.add(sun);

  if (isNight) {
    const moon = new THREE.DirectionalLight("#b9d8ff", 1.8);
    moon.position.set(24, 38, -30);
    scene.add(moon);
  }
}

function addGround(scene: THREE.Scene, theme: ThemePalette) {
  const ground = new THREE.Mesh(
    new THREE.PlaneGeometry(WORLD_SIZE * 1.22, WORLD_SIZE * 1.22, 1, 1),
    material(theme.ground, 0.9, 0.55),
  );
  ground.rotation.x = -Math.PI / 2;
  ground.receiveShadow = true;
  scene.add(ground);

  const river = new THREE.Mesh(
    new THREE.PlaneGeometry(8, WORLD_SIZE * 1.12, 1, 1),
    new THREE.MeshStandardMaterial({ color: theme.water, roughness: 0.42, metalness: 0.08, transparent: true, opacity: 0.78 }),
  );
  river.rotation.x = -Math.PI / 2;
  river.rotation.z = -0.22;
  river.position.set(-31, 0.035, 4);
  river.receiveShadow = true;
  scene.add(river);
}

function addRoadNetwork(scene: THREE.Scene, theme: ThemePalette) {
  const roadMat = material(theme.road, 0.82, 0.26);
  const roads = [
    { w: 27, d: 4.8, x: -23.5, z: 0 },
    { w: 27, d: 4.8, x: 23.5, z: 0 },
    { w: 4.8, d: 27, x: 0, z: -23.5 },
    { w: 4.8, d: 27, x: 0, z: 23.5 },
    { w: 21, d: 3.6, x: 0, z: -8.2 },
    { w: 21, d: 3.6, x: 0, z: 8.2 },
    { w: 3.6, d: 21, x: -8.2, z: 0 },
    { w: 3.6, d: 21, x: 8.2, z: 0 },
    { w: 26, d: 3.4, x: -23.5, z: 22 },
    { w: 26, d: 3.4, x: 23.5, z: 22 },
    { w: 3.4, d: 52, x: 23, z: 0 },
    { w: 25, d: 2.8, x: -23.5, z: -22 },
  ];
  roads.forEach((road) => {
    const mesh = new THREE.Mesh(new THREE.BoxGeometry(road.w, 0.12, road.d), roadMat);
    mesh.position.set(road.x, 0.08, road.z);
    mesh.receiveShadow = true;
    scene.add(mesh);
  });

  const stripeMat = new THREE.MeshBasicMaterial({ color: theme.roadLine });
  for (let i = -32; i <= 32; i += 7) {
    if (Math.abs(i) < 8) continue;
    const hStripe = new THREE.Mesh(new THREE.BoxGeometry(2.8, 0.03, 0.13), stripeMat);
    hStripe.position.set(i, 0.18, 0);
    scene.add(hStripe);
    const vStripe = new THREE.Mesh(new THREE.BoxGeometry(0.13, 0.03, 2.8), stripeMat);
    vStripe.position.set(0, 0.18, i);
    scene.add(vStripe);
  }

  const railMat = new THREE.MeshStandardMaterial({ color: "#4a4d4a", roughness: 0.48, metalness: 0.5 });
  [-1.1, 1.1].forEach((x) => {
    const rail = new THREE.Mesh(new THREE.BoxGeometry(0.18, 0.18, WORLD_SIZE * 0.72), railMat);
    rail.position.set(30 + x, 0.32, -2);
    scene.add(rail);
  });
}

function addCityHall(scene: THREE.Scene, selected: boolean) {
  const group = new THREE.Group();
  group.position.set(0, 0, 0);
  const base = roundedBox(5.4, 3.6, 4.7, 0.08, material("#d8ded4", 0.58, 0.36));
  base.position.y = 1.95;
  base.castShadow = true;
  base.receiveShadow = true;
  group.add(base);

  for (let i = -2; i <= 2; i += 1) {
    const column = new THREE.Mesh(new THREE.CylinderGeometry(0.18, 0.22, 2.4, 18), material("#f5f2e9", 0.46, 0.34));
    column.position.set(i * 0.8, 1.36, -2.42);
    column.castShadow = true;
    group.add(column);
  }

  const dome = new THREE.Mesh(new THREE.SphereGeometry(1.6, 32, 16, 0, Math.PI * 2, 0, Math.PI / 2), material("#6f8d83", 0.42, 0.5));
  dome.position.y = 3.82;
  dome.castShadow = true;
  group.add(dome);

  const plaza = roundedBox(9.8, 0.16, 8.6, 0.08, material("#d8d4c7", 0.8, 0.25));
  plaza.position.y = 0.08;
  plaza.receiveShadow = true;
  group.add(plaza);

  if (selected) {
    const ring = new THREE.Mesh(
      new THREE.TorusGeometry(4.4, 0.08, 12, 96),
      new THREE.MeshStandardMaterial({ color: "#2f7f73", emissive: "#2f7f73", emissiveIntensity: 0.2 }),
    );
    ring.rotation.x = Math.PI / 2;
    ring.position.y = 0.24;
    group.add(ring);
  }

  scene.add(group);
}

function addParksAndTrees(scene: THREE.Scene, city: CityState) {
  const treeCount = 28 + Math.min(28, city.freeActionCount * 4 + city.unlockedAreas.length * 2);
  const parkMat = material("#94b982", 0.92, 0.34);
  const park = new THREE.Mesh(new THREE.BoxGeometry(12, 0.12, 8), parkMat);
  park.position.set(-22, 0.1, 22);
  park.receiveShadow = true;
  scene.add(park);

  for (let i = 0; i < treeCount; i += 1) {
    const angle = i * 2.399;
    const radius = 8 + (i % 7) * 3.2;
    const x = Math.cos(angle) * radius - 8 + ((i % 5) - 2) * 0.7;
    const z = Math.sin(angle) * radius + 6 + ((i % 3) - 1) * 0.7;
    if (Math.abs(x) < 4 || Math.abs(z) < 4) continue;
    const tree = createTree(i % 3);
    tree.position.set(x, 0.08, z);
    scene.add(tree);
  }
}

function addVehicles(scene: THREE.Scene, animated: AnimatedVehicle[], city: CityState) {
  const vehicleCount = Math.max(4, Math.min(14, 4 + city.receiptCount));
  const routes = vehicleRoutes();
  for (let i = 0; i < vehicleCount; i += 1) {
    const group = new THREE.Group();
    const color = ["#d65245", "#e4b03d", "#3f7fb0", "#5f9f72", "#343f48"][i % 5];
    const body = new THREE.Mesh(new THREE.BoxGeometry(1.35, 0.48, 0.75), material(color, 0.45, 0.36));
    body.position.y = 0.54;
    body.castShadow = true;
    group.add(body);

    const cabin = new THREE.Mesh(new THREE.BoxGeometry(0.68, 0.34, 0.62), material("#cfe5e7", 0.25, 0.15));
    cabin.position.set(0.05, 0.92, 0);
    cabin.castShadow = true;
    group.add(cabin);

    const light = new THREE.PointLight("#fff3b0", 0.5, 3.2);
    light.position.set(0.75, 0.62, 0);
    group.add(light);

    scene.add(group);
    animated.push({
      group,
      phase: i / vehicleCount,
      speed: 0.045 + (i % 4) * 0.012,
      route: routes[i % routes.length],
    });
  }
}

function addCitizens(scene: THREE.Scene, citizens: AnimatedCitizen[], city: CityState) {
  const count = Math.max(10, Math.min(42, Math.floor(city.population / 6)));
  for (let i = 0; i < count; i += 1) {
    const group = new THREE.Group();
    const body = new THREE.Mesh(new THREE.CapsuleGeometry(0.13, 0.44, 4, 10), material(["#2f7f73", "#8466c7", "#d36b68", "#467eb9"][i % 4], 0.62, 0.2));
    body.position.y = 0.42;
    body.castShadow = true;
    group.add(body);

    const head = new THREE.Mesh(new THREE.SphereGeometry(0.14, 12, 8), material("#d9a56f", 0.5, 0.25));
    head.position.y = 0.84;
    group.add(head);

    const x = ((i * 9) % 54) - 27;
    const z = ((i * 13) % 50) - 25;
    const origin = new THREE.Vector3(clampAwayFromRoad(x), 0.16, clampAwayFromRoad(z));
    group.position.copy(origin);
    scene.add(group);
    citizens.push({ group, origin, phase: i * 0.47 });
  }
}

function addSeasonalDetails(scene: THREE.Scene, theme: AppSettings["theme"]) {
  if (theme === "sakura") {
    for (let i = 0; i < 42; i += 1) {
      const petal = new THREE.Mesh(new THREE.CircleGeometry(0.08, 8), new THREE.MeshBasicMaterial({ color: "#f0a7bd", transparent: true, opacity: 0.75 }));
      petal.position.set(((i * 11) % 64) - 32, 1.8 + (i % 9) * 0.42, ((i * 17) % 58) - 29);
      petal.rotation.x = Math.PI / 2;
      petal.userData.floatPhase = i * 0.4;
      petal.userData.baseY = petal.position.y;
      scene.add(petal);
    }
  }

  if (theme === "winter") {
    const snow = new THREE.Mesh(new THREE.PlaneGeometry(WORLD_SIZE * 1.1, WORLD_SIZE * 1.1), new THREE.MeshBasicMaterial({ color: "#f7fbfb", transparent: true, opacity: 0.18 }));
    snow.rotation.x = -Math.PI / 2;
    snow.position.y = 0.19;
    scene.add(snow);
  }
}

function animateVehicles(vehicles: AnimatedVehicle[], elapsed: number) {
  vehicles.forEach((vehicle) => {
    const route = vehicle.route;
    const progress = (elapsed * vehicle.speed + vehicle.phase) % 1;
    const { position, angle } = pointOnRoute(route, progress);
    vehicle.group.position.copy(position);
    vehicle.group.position.y = 0.15;
    vehicle.group.rotation.y = angle;
  });
}

function vehicleRoutes() {
  return [
    [
      new THREE.Vector3(-35, 0.15, -1.35),
      new THREE.Vector3(-10.5, 0.15, -1.35),
      new THREE.Vector3(-8.2, 0.15, -8.2),
      new THREE.Vector3(8.2, 0.15, -8.2),
      new THREE.Vector3(10.5, 0.15, -1.35),
      new THREE.Vector3(35, 0.15, -1.35),
      new THREE.Vector3(35, 0.15, 1.35),
      new THREE.Vector3(10.5, 0.15, 1.35),
      new THREE.Vector3(8.2, 0.15, 8.2),
      new THREE.Vector3(-8.2, 0.15, 8.2),
      new THREE.Vector3(-10.5, 0.15, 1.35),
      new THREE.Vector3(-35, 0.15, 1.35),
    ],
    [
      new THREE.Vector3(1.35, 0.15, -35),
      new THREE.Vector3(1.35, 0.15, -10.5),
      new THREE.Vector3(8.2, 0.15, -8.2),
      new THREE.Vector3(8.2, 0.15, 8.2),
      new THREE.Vector3(1.35, 0.15, 10.5),
      new THREE.Vector3(1.35, 0.15, 35),
      new THREE.Vector3(-1.35, 0.15, 35),
      new THREE.Vector3(-1.35, 0.15, 10.5),
      new THREE.Vector3(-8.2, 0.15, 8.2),
      new THREE.Vector3(-8.2, 0.15, -8.2),
      new THREE.Vector3(-1.35, 0.15, -10.5),
      new THREE.Vector3(-1.35, 0.15, -35),
    ],
    [
      new THREE.Vector3(21.65, 0.15, -26),
      new THREE.Vector3(21.65, 0.15, 0),
      new THREE.Vector3(21.65, 0.15, 22),
      new THREE.Vector3(34, 0.15, 22),
      new THREE.Vector3(34, 0.15, 25),
      new THREE.Vector3(24.35, 0.15, 25),
      new THREE.Vector3(24.35, 0.15, 0),
      new THREE.Vector3(24.35, 0.15, -26),
    ],
  ];
}

function pointOnRoute(route: THREE.Vector3[], progress: number) {
  const lengths = route.map((point, index) => point.distanceTo(route[(index + 1) % route.length]));
  const total = lengths.reduce((sum, value) => sum + value, 0);
  let distance = progress * total;

  for (let index = 0; index < route.length; index += 1) {
    const start = route[index];
    const end = route[(index + 1) % route.length];
    const length = lengths[index];
    if (distance <= length) {
      const ratio = length === 0 ? 0 : distance / length;
      const position = start.clone().lerp(end, ratio);
      const direction = end.clone().sub(start);
      return { position, angle: Math.atan2(direction.x, direction.z) };
    }
    distance -= length;
  }

  return { position: route[0].clone(), angle: 0 };
}

function animateCitizens(citizens: AnimatedCitizen[], elapsed: number) {
  citizens.forEach((citizen) => {
    citizen.group.position.x = citizen.origin.x + Math.sin(elapsed * 0.52 + citizen.phase) * 0.72;
    citizen.group.position.z = citizen.origin.z + Math.cos(elapsed * 0.44 + citizen.phase) * 0.72;
    citizen.group.position.y = citizen.origin.y + Math.abs(Math.sin(elapsed * 2.6 + citizen.phase)) * 0.045;
    citizen.group.rotation.y = elapsed * 0.4 + citizen.phase;
  });
}

function addDistrictDetails(group: THREE.Group, categoryId: CategoryId, level: number, isNight: boolean) {
  if (categoryId === "daily" || categoryId === "housing") {
    for (let i = 0; i < Math.min(5, level + 2); i += 1) {
      const tree = createTree(i);
      tree.position.set(-3 + i * 1.5, 0.12, 3.2);
      group.add(tree);
    }
  }

  if (categoryId === "transport" || categoryId === "travel") {
    const platform = new THREE.Mesh(new THREE.BoxGeometry(6.8, 0.24, 1.4), material("#d8d4c7", 0.74, 0.28));
    platform.position.set(0, 0.34, 3.3);
    platform.castShadow = true;
    group.add(platform);
  }

  if (isNight) {
    for (let i = 0; i < 4; i += 1) {
      const lamp = createStreetLamp();
      lamp.position.set(-3 + i * 2, 0.15, -3.4);
      group.add(lamp);
    }
  }
}

function addWindows(group: THREE.Group, width: number, height: number, depth: number, isNight: boolean, color: number) {
  const rows = Math.max(1, Math.floor(height / 1.05));
  const cols = Math.max(1, Math.floor(width / 0.55));
  const lit = isNight ? new THREE.Color(color).lerp(new THREE.Color("#fff4b8"), 0.72).getHex() : "#dbe9ef";
  const windowMat = new THREE.MeshBasicMaterial({ color: lit, transparent: true, opacity: isNight ? 0.9 : 0.52 });
  for (let row = 0; row < rows; row += 1) {
    for (let col = 0; col < cols; col += 1) {
      if ((row + col) % 4 === 0 && !isNight) continue;
      const pane = new THREE.Mesh(new THREE.PlaneGeometry(0.23, 0.32), windowMat);
      pane.position.set(-width / 2 + 0.42 + col * 0.52, -height / 2 + 0.72 + row * 0.78, depth / 2 + 0.006);
      group.add(pane);
    }
  }
}

function addShopDetails(group: THREE.Group, width: number, depth: number, categoryId: CategoryId, variant: number) {
  const color = categoryId === "cafe" ? "#7a4f34" : "#cf4f3e";
  const awning = new THREE.Mesh(new THREE.BoxGeometry(width + 0.32, 0.18, 0.58), material(color, 0.42, 0.28));
  awning.position.set(0, -0.34, depth / 2 + 0.28);
  awning.castShadow = true;
  group.add(awning);

  if (categoryId === "cafe" && variant % 2 === 0) {
    const table = new THREE.Mesh(new THREE.CylinderGeometry(0.38, 0.38, 0.08, 24), material("#d4c3a4", 0.56, 0.26));
    table.position.set(0.9, -0.76, depth / 2 + 1.1);
    group.add(table);
    const umbrella = new THREE.Mesh(new THREE.ConeGeometry(0.72, 0.42, 24), material("#e6d9c6", 0.5, 0.28));
    umbrella.position.set(0.9, -0.28, depth / 2 + 1.1);
    group.add(umbrella);
  }
}

function addStationDetails(group: THREE.Group, width: number, height: number, depth: number) {
  const sign = new THREE.Mesh(new THREE.BoxGeometry(width * 0.64, 0.42, 0.1), material("#f4ca4f", 0.35, 0.28));
  sign.position.set(0, height * 0.14, depth / 2 + 0.08);
  group.add(sign);
}

function addLibraryDetails(group: THREE.Group, width: number, height: number, depth: number) {
  for (let i = 0; i < 4; i += 1) {
    const column = new THREE.Mesh(new THREE.CylinderGeometry(0.11, 0.13, 1.3, 16), material("#f5f2e9", 0.5, 0.26));
    column.position.set(-width / 2 + 0.42 + i * (width - 0.84) / 3, -height / 2 + 0.68, depth / 2 + 0.1);
    group.add(column);
  }
}

function addTheaterDetails(group: THREE.Group, width: number, height: number, depth: number, isNight: boolean) {
  const marquee = new THREE.Mesh(
    new THREE.BoxGeometry(width + 0.2, 0.52, 0.2),
    new THREE.MeshStandardMaterial({ color: "#f4d45f", emissive: "#f4d45f", emissiveIntensity: isNight ? 0.8 : 0.2 }),
  );
  marquee.position.set(0, height * 0.03, depth / 2 + 0.12);
  group.add(marquee);
}

function addDigitalTower(group: THREE.Group, height: number, isNight: boolean) {
  const mast = new THREE.Mesh(new THREE.CylinderGeometry(0.08, 0.12, height + 2.8, 12), material("#26343a", 0.34, 0.6));
  mast.position.set(0, 1.5, 0);
  group.add(mast);
  const glow = new THREE.PointLight("#6cf6ff", isNight ? 2.8 : 0.75, 9);
  glow.position.set(0, height + 1.7, 0);
  group.add(glow);
}

function addMedicalCross(group: THREE.Group, width: number, height: number, depth: number, isNight: boolean) {
  const crossMat = new THREE.MeshStandardMaterial({ color: "#f4ffff", emissive: "#b5fff2", emissiveIntensity: isNight ? 0.8 : 0.12 });
  const h = new THREE.Mesh(new THREE.BoxGeometry(0.8, 0.18, 0.08), crossMat);
  const v = new THREE.Mesh(new THREE.BoxGeometry(0.18, 0.8, 0.08), crossMat);
  h.position.set(0, height * 0.08, depth / 2 + 0.08);
  v.position.copy(h.position);
  group.add(h, v);
}

function addHotelSign(group: THREE.Group, width: number, height: number, depth: number, isNight: boolean) {
  const sign = new THREE.Mesh(
    new THREE.BoxGeometry(0.4, height * 0.78, 0.12),
    new THREE.MeshStandardMaterial({ color: "#4b9dc0", emissive: "#80d4ff", emissiveIntensity: isNight ? 0.7 : 0.1 }),
  );
  sign.position.set(width / 2 + 0.18, 0, depth / 2 + 0.06);
  group.add(sign);
}

function addGiftAwning(group: THREE.Group, width: number, depth: number) {
  const ribbon = new THREE.Mesh(new THREE.BoxGeometry(0.22, 0.18, depth + 0.34), material("#ffd2cf", 0.48, 0.24));
  ribbon.position.y = 0.15;
  group.add(ribbon);
  const front = new THREE.Mesh(new THREE.BoxGeometry(width + 0.2, 0.2, 0.24), material("#d36b68", 0.48, 0.24));
  front.position.set(0, -0.3, depth / 2 + 0.18);
  group.add(front);
}

function addRetailFront(group: THREE.Group, width: number, height: number, depth: number) {
  const glass = new THREE.Mesh(
    new THREE.PlaneGeometry(width * 0.72, Math.min(1.2, height * 0.42)),
    new THREE.MeshStandardMaterial({ color: "#dff4f6", metalness: 0.05, roughness: 0.14, transparent: true, opacity: 0.76 }),
  );
  glass.position.set(0, -height / 2 + 0.9, depth / 2 + 0.01);
  group.add(glass);
}

function createTree(variant: number) {
  const group = new THREE.Group();
  const trunk = new THREE.Mesh(new THREE.CylinderGeometry(0.12, 0.16, 0.9, 10), material("#7b563a", 0.72, 0.24));
  trunk.position.y = 0.55;
  trunk.castShadow = true;
  const leaf = new THREE.Mesh(
    variant % 2 === 0 ? new THREE.SphereGeometry(0.62, 16, 12) : new THREE.ConeGeometry(0.68, 1.2, 16),
    material(["#5f9f72", "#789b54", "#6aa36d"][variant % 3], 0.84, 0.3),
  );
  leaf.position.y = 1.24;
  leaf.castShadow = true;
  group.add(trunk, leaf);
  return group;
}

function createStreetLamp() {
  const group = new THREE.Group();
  const pole = new THREE.Mesh(new THREE.CylinderGeometry(0.04, 0.05, 1.4, 10), material("#343f48", 0.36, 0.52));
  pole.position.y = 0.82;
  const bulb = new THREE.Mesh(
    new THREE.SphereGeometry(0.13, 12, 8),
    new THREE.MeshStandardMaterial({ color: "#fff3bd", emissive: "#fff3bd", emissiveIntensity: 0.95 }),
  );
  bulb.position.y = 1.55;
  const light = new THREE.PointLight("#ffeeb2", 0.75, 5.5);
  light.position.y = 1.55;
  group.add(pole, bulb, light);
  return group;
}

function roundedBox(width: number, height: number, depth: number, _radius: number, mat: THREE.Material) {
  return new THREE.Mesh(new THREE.BoxGeometry(width, height, depth), mat);
}

function roofMesh(width: number, height: number, depth: number, color: number, categoryId: CategoryId) {
  if (categoryId === "housing" || categoryId === "daily" || categoryId === "education") {
    const shape = new THREE.Shape();
    shape.moveTo(-width / 2, 0);
    shape.lineTo(0, height);
    shape.lineTo(width / 2, 0);
    shape.lineTo(-width / 2, 0);
    const geometry = new THREE.ExtrudeGeometry(shape, { depth, bevelEnabled: false });
    geometry.center();
    const roof = new THREE.Mesh(geometry, material(color, 0.5, 0.34));
    roof.rotation.y = Math.PI / 2;
    return roof;
  }
  return new THREE.Mesh(new THREE.BoxGeometry(width, height, depth), material(color, 0.48, 0.32));
}

function buildingHeight(building: BuildingView, index: number) {
  const amountFactor = building.relatedAmount > 0 ? Math.min(3.2, Math.log10(building.relatedAmount + 1) * 0.36) : 0.5;
  return 1.9 + building.level * 0.95 + amountFactor + (index % 4) * 0.62;
}

function districtOffset(index: number, count: number) {
  if (index === 0) return { x: 0, z: 0 };
  const angle = (index / Math.max(count, 2)) * Math.PI * 2;
  const radius = 1.8 + (index % 3) * 0.8;
  return { x: Math.cos(angle) * radius, z: Math.sin(angle) * radius };
}

function categoryPosition(categoryId: CategoryId) {
  const centers: Record<CategoryId, [number, number]> = {
    food: [-15, -12],
    cafe: [-14, 12],
    transport: [14, 12],
    daily: [-27, 11],
    fashion: [15, -18],
    entertainment: [-12, -30],
    education: [-27, -16],
    beauty: [17, -31],
    medical: [-31, -8],
    travel: [32, 11],
    subscription: [32, -29],
    gift: [-13, 32],
    housing: [-31, 31],
    other: [32, 32],
  };
  const [x, z] = centers[categoryId];
  return new THREE.Vector3(x, 0, z);
}

function material(color: string | number, roughness = 0.6, metalness = 0.22) {
  return new THREE.MeshStandardMaterial({ color, roughness, metalness });
}

function clampAwayFromRoad(value: number) {
  if (Math.abs(value) < 4) return value < 0 ? -5.8 : 5.8;
  return value;
}

function disposeScene(scene: THREE.Scene) {
  scene.traverse((object) => {
    const mesh = object as THREE.Mesh;
    if (mesh.geometry) mesh.geometry.dispose();
    const mat = mesh.material;
    if (Array.isArray(mat)) mat.forEach((item) => item.dispose());
    else if (mat) mat.dispose();
  });
}

type ThemePalette = ReturnType<typeof resolveTheme>;

function resolveTheme(theme: AppSettings["theme"]) {
  const palettes = {
    standard: {
      sky: "#dbeff0",
      sun: "#fff2d0",
      ground: "#cfe2c5",
      pavement: "#d8d4c7",
      road: "#59615d",
      roadLine: "#f3e8a5",
      water: "#80bfd0",
    },
    sakura: {
      sky: "#f2dfe7",
      sun: "#fff1dc",
      ground: "#d5e4ce",
      pavement: "#ddd0cc",
      road: "#5a5f61",
      roadLine: "#f3e8a5",
      water: "#9bc7d6",
    },
    summer: {
      sky: "#c8ebf3",
      sun: "#fff0b8",
      ground: "#c8e0bb",
      pavement: "#d8d3bf",
      road: "#555f5e",
      roadLine: "#f5e98b",
      water: "#65b7d1",
    },
    autumn: {
      sky: "#eadbc5",
      sun: "#ffd79a",
      ground: "#d7d7b4",
      pavement: "#dac6aa",
      road: "#5b5750",
      roadLine: "#edda8b",
      water: "#7fb0c0",
    },
    winter: {
      sky: "#dfeaf0",
      sun: "#eff8ff",
      ground: "#e6eeee",
      pavement: "#d6dddd",
      road: "#596066",
      roadLine: "#f8fbfb",
      water: "#a6ccda",
    },
    night: {
      sky: "#172527",
      sun: "#9fc7ff",
      ground: "#334b40",
      pavement: "#59625d",
      road: "#263135",
      roadLine: "#d6c36d",
      water: "#315e72",
    },
  };
  return palettes[theme] ?? palettes.standard;
}

function resolveIsNight(theme: AppSettings["theme"]) {
  const hour = new Date().getHours();
  return theme === "night" || hour >= 18 || hour < 5;
}
