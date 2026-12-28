// src/core/dualsenseParts.ts
import {
  AdditiveBlending,
  BackSide,
  BufferAttribute,
  BufferGeometry,
  Box3,
  Color,
  Group,
  LineBasicMaterial,
  LineSegments,
  Mesh,
  MeshBasicMaterial,
  MeshStandardMaterial,
  Vector3
} from "three";
var FACE_BUTTONS = [
  ["buttonA", 0.6225, 0.129],
  ["buttonB", 0.7702, 0.2757],
  ["buttonX", 0.4764, 0.276],
  ["buttonY", 0.6225, 0.423]
];
var DPAD_BUTTONS = [
  ["dpadUp", -0.6202, 0.3726],
  ["dpadDown", -0.6262, 0.1801],
  ["dpadLeft", -0.7195, 0.2796],
  ["dpadRight", -0.5274, 0.2735]
];
var distance2d = (descriptor, x, y) => Math.hypot(descriptor.center.x - x, descriptor.center.y - y);
var classifyDualSenseComponent = (descriptor, sourceMeshIndex) => {
  const { center, size, triangleCount } = descriptor;
  if (sourceMeshIndex === 0) {
    if (Math.abs(center.x) < 0.04 && center.y > 0.4 && size.x > 0.72 && size.y > 0.2) {
      return "touchpad";
    }
    if (Math.abs(Math.abs(center.x) - 0.3176) < 0.035 && Math.abs(center.y) < 0.04 && size.x > 0.22 && size.x < 0.3) {
      return center.x < 0 ? "leftStickClick" : "rightStickClick";
    }
    return null;
  }
  if (sourceMeshIndex !== 1) return null;
  if (triangleCount >= 700 && triangleCount <= 1200 && size.x < 0.17 && size.y < 0.17) {
    const face = FACE_BUTTONS.find(([, x, y]) => distance2d(descriptor, x, y) < 0.035);
    if (face) return face[0];
  }
  if (triangleCount >= 1500 && triangleCount <= 3100 && size.x < 0.18 && size.y < 0.18) {
    const direction = DPAD_BUTTONS.find(([, x, y]) => distance2d(descriptor, x, y) < 0.04);
    if (direction) return direction[0];
  }
  if (Math.abs(Math.abs(center.x) - 0.3176) < 0.035 && Math.abs(center.y) < 0.04 && size.x > 0.22 && size.x < 0.3) {
    return center.x < 0 ? "leftStickClick" : "rightStickClick";
  }
  if (Math.abs(Math.abs(center.x) - 0.4672) < 0.04 && Math.abs(center.y - 0.4965) < 0.05 && size.x < 0.08 && size.y < 0.12) {
    return center.x < 0 ? "view" : "menu";
  }
  if (Math.abs(center.x) < 0.08 && center.y > -0.05 && center.y < 0.08 && center.z > 0.22 && size.x < 0.17 && size.y < 0.13 && triangleCount >= 1100) {
    return "home";
  }
  if (Math.abs(Math.abs(center.x) - 0.6235) < 0.055 && Math.abs(center.y - 0.595) < 0.055 && center.z > 0) {
    return center.x < 0 ? "leftShoulder" : "rightShoulder";
  }
  if (Math.abs(Math.abs(center.x) - 0.6052) < 0.055 && Math.abs(center.y - 0.5742) < 0.055 && center.z < 0) {
    return center.x < 0 ? "leftTrigger" : "rightTrigger";
  }
  return null;
};
var pointKey = (positions, index) => `${Math.round(positions.getX(index) * 1e5)}:${Math.round(
  positions.getY(index) * 1e5
)}:${Math.round(positions.getZ(index) * 1e5)}`;
var attributeValue = (attribute, index, component) => {
  switch (component) {
    case 0:
      return attribute.getX(index);
    case 1:
      return attribute.getY(index);
    case 2:
      return attribute.getZ(index);
    case 3:
      return attribute.getW(index);
    default:
      return 0;
  }
};
var splitBufferGeometryIntoComponents = (geometry) => {
  const positions = geometry.getAttribute("position");
  if (!positions) return [];
  const indices = geometry.getIndex();
  const triangleCount = (indices?.count ?? positions.count) / 3;
  const triangles = [];
  const trianglesByPoint = /* @__PURE__ */ new Map();
  for (let triangle = 0; triangle < triangleCount; triangle += 1) {
    const sourceIndices = [0, 1, 2].map(
      (offset) => indices ? indices.getX(triangle * 3 + offset) : triangle * 3 + offset
    );
    triangles.push(sourceIndices);
    for (const sourceIndex of sourceIndices) {
      const key = pointKey(positions, sourceIndex);
      trianglesByPoint.set(key, [...trianglesByPoint.get(key) ?? [], triangle]);
    }
  }
  const visited = /* @__PURE__ */ new Set();
  const components = [];
  for (let start = 0; start < triangleCount; start += 1) {
    if (visited.has(start)) continue;
    const pending = [start];
    const memberTriangles = [];
    visited.add(start);
    while (pending.length > 0) {
      const triangle = pending.pop();
      if (triangle === void 0) break;
      memberTriangles.push(triangle);
      for (const sourceIndex of triangles[triangle]) {
        for (const neighbor of trianglesByPoint.get(pointKey(positions, sourceIndex)) ?? []) {
          if (visited.has(neighbor)) continue;
          visited.add(neighbor);
          pending.push(neighbor);
        }
      }
    }
    const componentGeometry = new BufferGeometry();
    for (const [name, source] of Object.entries(geometry.attributes)) {
      const attribute = source;
      const values = [];
      for (const triangle of memberTriangles) {
        for (const sourceIndex of triangles[triangle]) {
          for (let component = 0; component < attribute.itemSize; component += 1) {
            values.push(attributeValue(attribute, sourceIndex, component));
          }
        }
      }
      const ArrayType = attribute.array.constructor;
      componentGeometry.setAttribute(
        name,
        new BufferAttribute(
          new ArrayType(values),
          attribute.itemSize,
          attribute.normalized
        )
      );
    }
    componentGeometry.computeBoundingBox();
    componentGeometry.computeBoundingSphere();
    const bounds = componentGeometry.boundingBox ?? new Box3();
    const center = bounds.getCenter(new Vector3());
    const size = bounds.getSize(new Vector3());
    componentGeometry.translate(-center.x, -center.y, -center.z);
    componentGeometry.computeBoundingBox();
    componentGeometry.computeBoundingSphere();
    components.push({
      geometry: componentGeometry,
      center,
      size,
      triangleCount: memberTriangles.length,
      sourceIndices: memberTriangles.flatMap((triangle) => triangles[triangle])
    });
  }
  return components;
};
var cloneMaterial = (material) => (Array.isArray(material) ? material[0] : material).clone();
var styleDualSensePartMaterial = (input, material) => {
  if (!material) return;
  if (input === "touchpad") {
    material.map = null;
    material.color.set("#f4f3ef");
    material.roughness = 0.56;
    material.metalness = 0.015;
    return;
  }
  if (input.startsWith("dpad")) {
    material.color.set("#b5b4b1");
    material.roughness = 0.42;
    return;
  }
  if (["buttonA", "buttonB", "buttonX", "buttonY", "view", "menu"].includes(input)) {
    if (input.startsWith("button")) material.map = null;
    material.color.set("#bbbcbf");
    material.roughness = 0.36;
  }
};
var symbolGeometry = (input, z) => {
  const size = 0.037;
  const points = [];
  const segment = (x1, y1, x2, y2) => {
    points.push(x1, y1, z, x2, y2, z);
  };
  if (input === "buttonA") {
    segment(-size, -size, size, size);
    segment(-size, size, size, -size);
  } else if (input === "buttonX") {
    segment(-size, -size, size, -size);
    segment(size, -size, size, size);
    segment(size, size, -size, size);
    segment(-size, size, -size, -size);
  } else if (input === "buttonY") {
    segment(0, size * 1.12, size, -size * 0.78);
    segment(size, -size * 0.78, -size, -size * 0.78);
    segment(-size, -size * 0.78, 0, size * 1.12);
  } else if (input === "buttonB") {
    const steps = 28;
    for (let index = 0; index < steps; index += 1) {
      const start = index / steps * Math.PI * 2;
      const end = (index + 1) / steps * Math.PI * 2;
      segment(Math.cos(start) * size, Math.sin(start) * size, Math.cos(end) * size, Math.sin(end) * size);
    }
  } else {
    return null;
  }
  const geometry = new BufferGeometry();
  geometry.setAttribute("position", new BufferAttribute(new Float32Array(points), 3));
  return geometry;
};
var addFaceButtonSymbols = (parts) => {
  for (const input of ["buttonA", "buttonB", "buttonX", "buttonY"]) {
    const records = parts.get(input);
    if (!records?.length) continue;
    const front = [...records].sort((left, right) => right.restPosition.z - left.restPosition.z)[0];
    front.mesh.geometry.computeBoundingBox();
    const z = (front.mesh.geometry.boundingBox?.max.z ?? 0.03) + 16e-4;
    const geometry = symbolGeometry(input, z);
    if (!geometry) continue;
    const material = new LineBasicMaterial({
      color: "#464b55",
      transparent: true,
      opacity: 0.96,
      toneMapped: false
    });
    const symbol = new LineSegments(geometry, material);
    symbol.name = `dualsense-symbol:${input}`;
    symbol.renderOrder = 85;
    front.mesh.add(symbol);
    front.symbolMaterial = material;
  }
};
var splitDualSenseIntoParts = (model) => {
  const sourceMeshes = [];
  model.traverse((object) => {
    if (object instanceof Mesh && object.geometry instanceof BufferGeometry) {
      sourceMeshes.push(object);
    }
  });
  const raycastMeshes = [];
  const parts = /* @__PURE__ */ new Map();
  sourceMeshes.forEach((sourceMesh, sourceMeshIndex) => {
    const parent = sourceMesh.parent;
    if (!parent) return;
    const sourceGeometry = sourceMesh.geometry;
    const components = splitBufferGeometryIntoComponents(sourceGeometry);
    const componentGroup = new Group();
    componentGroup.name = `${sourceMesh.name || "mesh"}:components`;
    componentGroup.position.copy(sourceMesh.position);
    componentGroup.quaternion.copy(sourceMesh.quaternion);
    componentGroup.scale.copy(sourceMesh.scale);
    componentGroup.visible = sourceMesh.visible;
    componentGroup.renderOrder = sourceMesh.renderOrder;
    parent.add(componentGroup);
    const remainderIndices = [];
    for (const component of components) {
      const input = classifyDualSenseComponent(component, sourceMeshIndex);
      if (!input) {
        remainderIndices.push(...component.sourceIndices);
        component.geometry.dispose();
        continue;
      }
      const material = cloneMaterial(sourceMesh.material);
      const componentMesh = new Mesh(component.geometry, material);
      componentMesh.name = `dualsense-part:${input}`;
      componentMesh.position.copy(component.center);
      componentMesh.castShadow = sourceMesh.castShadow;
      componentMesh.receiveShadow = sourceMesh.receiveShadow;
      componentMesh.userData.controllerInput = input;
      componentGroup.add(componentMesh);
      raycastMeshes.push(componentMesh);
      const standardMaterial = material instanceof MeshStandardMaterial ? material : null;
      styleDualSensePartMaterial(input, standardMaterial);
      const haloMaterial = new MeshBasicMaterial({
        // No colour of its own: DualSenseScene gives the halo its tone's colour before it is ever shown.
        transparent: true,
        opacity: 0,
        side: BackSide,
        depthWrite: false,
        blending: AdditiveBlending,
        toneMapped: false
      });
      const halo = new Mesh(component.geometry, haloMaterial);
      halo.name = `dualsense-glow:${input}`;
      halo.scale.setScalar(1.09);
      halo.renderOrder = 70;
      halo.visible = false;
      componentMesh.add(halo);
      const record = {
        mesh: componentMesh,
        material: standardMaterial,
        halo,
        restPosition: componentMesh.position.clone(),
        restRotation: componentMesh.rotation.clone(),
        baseColor: standardMaterial?.color.clone() ?? new Color(),
        baseEmissive: standardMaterial?.emissive.clone() ?? new Color(0, 0, 0),
        baseEmissiveIntensity: standardMaterial?.emissiveIntensity ?? 0,
        baseRoughness: standardMaterial?.roughness ?? 0.5,
        highlight: 0,
        emphasis: 0,
        pressed: false,
        focused: false,
        tone: "none"
      };
      parts.set(input, [...parts.get(input) ?? [], record]);
    }
    const baseGeometry = sourceGeometry.clone();
    baseGeometry.setIndex(remainderIndices);
    baseGeometry.computeBoundingBox();
    baseGeometry.computeBoundingSphere();
    sourceMesh.geometry = baseGeometry;
    sourceGeometry.dispose();
  });
  addFaceButtonSymbols(parts);
  return { raycastMeshes, parts };
};

// src/core/dualsenseRoles.ts
import { BufferAttribute as BufferAttribute2 } from "three";

// src/core/dualsenseRoles.json
var dualsenseRoles_default = { model: "534f153ab1ff1e0c9c8213a75bc9167ec6b5336fea9e3536ca8e6f6e81605efc", meshes: [{ name: "defaultMaterial", material: "1011", count: 24728, roles: "0x6470,1x1579,0x1,1x2,0x3,1x11544,0x2282,2x42,1x9,2x4,1x39,2x97,1x9,2x2,1x3,2x1,1x9,2x1,1x27,2x93,1x6,2x4,1x2,2x5,1x6,2x6,1x4,2x3,1x4,2x4,1x4,2x2,1x4,2x1,1x2,2x8,1x24,2x1,1x1,2x108,1x4,2x2,1x4,2x6,1x6,2x4,1x4,2x3,1x4,2x2,1x4,2x3,1x17,2x60,1x8,2x3,1x38,2x94,1x7,2x2,1x2,2x1,1x11,2x1,1x25,2x91,1x4,2x3,1x1,2x2,1x1,2x4,1x6,2x6,1x4,2x2,1x4,2x4,1x4,2x2,1x4,2x1,1x2,2x8,1x24,2x105,1x4,2x2,1x4,2x6,1x4,2x4,1x4,2x3,1x4,2x2,1x4,2x2,1x16,2x21,1x1635" }, { name: "defaultMaterial_1", material: "1001", count: 29181, roles: "0x243,1x487,0x75,1x41,0x32,1x1,0x42,1x10,0x2,1x9,0x3,1x22,0x2,1x10,0x1,1x11,0x2,1x5,0x2,1x29,0x2,1x17,0x1,1x5,0x2,1x34,0x3,1x10,0x1,1x1,0x3,1x9,0x4,1x2,0x2,1x19,0x1,1x6,0x2,1x7,0x1,1x2,0x2,1x515,0x75,1x38,0x75,1x6,0x2,1x10,0x4,1x24,0x1,1x7,0x1,1x10,0x2,1x3,0x2,1x6,0x1,1x11,0x1,1x7,0x2,1x10,0x2,1x14,0x2,1x2,0x1,1x1,0x3,1x29,0x4,1x14,0x1,1x9,0x4,1x2,0x2,1x3,0x1,1x27,0x1,1x125,0x1236,1x519,0x225,1x5957,0x14406,1x3688,0x219,1x68,0x9,1x158,0x54,1x174,0x243" }, { name: "defaultMaterial_2", material: "1002", count: 7482, roles: "0x7482" }] };

// src/core/dualsenseRoles.ts
var ROLE_ATTRIBUTE = "dsRole";
function decodeRoles(text, count) {
  const out = new Float32Array(count);
  let at = 0;
  for (const run of text ? text.split(",") : []) {
    const [value, length] = run.split("x").map(Number);
    if (!Number.isFinite(value) || !Number.isFinite(length) || at + length > count) return null;
    out.fill(value, at, at + length);
    at += length;
  }
  return at === count ? out : null;
}
var bakedRoles = dualsenseRoles_default;
function applyRoles(geometries, roles = bakedRoles) {
  let applied = 0;
  geometries.forEach((geometry, i) => {
    const entry = roles.meshes[i], count = geometry.getAttribute("position")?.count ?? 0;
    const values = entry && entry.count === count ? decodeRoles(entry.roles, count) : null;
    if (!values) return;
    geometry.setAttribute(ROLE_ATTRIBUTE, new BufferAttribute2(values, 1));
    applied++;
  });
  return applied;
}
export {
  ROLE_ATTRIBUTE,
  applyRoles,
  splitDualSenseIntoParts
};
