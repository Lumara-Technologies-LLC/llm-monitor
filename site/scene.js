import * as THREE from 'three';
import { RoomEnvironment } from 'three/addons/environments/RoomEnvironment.js';

const canvas = document.getElementById('scene-canvas');
if (canvas) {
  try {
    const reducedMotionQuery = window.matchMedia('(prefers-reduced-motion: reduce)');
    let reducedMotion = reducedMotionQuery.matches;

    const renderer = new THREE.WebGLRenderer({
      canvas,
      alpha: true,
      antialias: true,
      powerPreference: 'low-power'
    });
    renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
    renderer.setSize(window.innerWidth, window.innerHeight);
    renderer.toneMapping = THREE.ACESFilmicToneMapping;
    renderer.toneMappingExposure = 1.04;

    const scene = new THREE.Scene();
    const pmrem = new THREE.PMREMGenerator(renderer);
    scene.environment = pmrem.fromScene(new RoomEnvironment(), 0.04).texture;
    pmrem.dispose();

    const camera = new THREE.PerspectiveCamera(40, window.innerWidth / window.innerHeight, 0.1, 100);
    camera.position.set(0, 0, 15.5);

    const keyLight = new THREE.DirectionalLight(0xffffff, 1.35);
    keyLight.position.set(7, 10, 10);
    scene.add(keyLight);

    const coolRim = new THREE.DirectionalLight(0x8ec0ff, 1.1);
    coolRim.position.set(-9, 5, 6);
    scene.add(coolRim);

    const warmFill = new THREE.DirectionalLight(0xffe5c4, 0.85);
    warmFill.position.set(6, -6, 8);
    scene.add(warmFill);

    const liquidGlassMat = new THREE.MeshPhysicalMaterial({
      color: 0xcbe0ff,
      roughness: 0.14,
      metalness: 0.08,
      transmission: 0.62,
      ior: 1.46,
      thickness: 1.4,
      clearcoat: 1.0,
      clearcoatRoughness: 0.08,
      envMapIntensity: 1.15
    });

    const warmGlassMat = new THREE.MeshPhysicalMaterial({
      color: 0xe9dcc8,
      roughness: 0.18,
      metalness: 0.08,
      transmission: 0.48,
      ior: 1.42,
      thickness: 1.1,
      clearcoat: 1.0,
      clearcoatRoughness: 0.1
    });

    const titaniumMat = new THREE.MeshPhysicalMaterial({
      color: 0xcfd5de,
      roughness: 0.24,
      metalness: 0.82,
      clearcoat: 0.45,
      clearcoatRoughness: 0.18
    });

    const appleBlueGlassMat = new THREE.MeshPhysicalMaterial({
      color: 0x3b8eea,
      roughness: 0.16,
      metalness: 0.12,
      transmission: 0.42,
      ior: 1.45,
      thickness: 0.9,
      clearcoat: 1.0,
      clearcoatRoughness: 0.08
    });

    const sageGlassMat = new THREE.MeshPhysicalMaterial({
      color: 0x4eab87,
      roughness: 0.18,
      metalness: 0.08,
      transmission: 0.44,
      ior: 1.44,
      thickness: 0.9,
      clearcoat: 1.0,
      clearcoatRoughness: 0.1
    });

    const pearlCeramicMat = new THREE.MeshPhysicalMaterial({
      color: 0xf4efe6,
      roughness: 0.28,
      metalness: 0.05,
      clearcoat: 0.85,
      clearcoatRoughness: 0.12
    });

    function createRoundedTile(width, height, radius, depth) {
      const s = new THREE.Shape();
      const x = -width / 2;
      const y = -height / 2;
      s.moveTo(x + radius, y);
      s.lineTo(x + width - radius, y);
      s.quadraticCurveTo(x + width, y, x + width, y + radius);
      s.lineTo(x + width, y + height - radius);
      s.quadraticCurveTo(x + width, y + height, x + width - radius, y + height);
      s.lineTo(x + radius, y + height);
      s.quadraticCurveTo(x, y + height, x, y + height - radius);
      s.lineTo(x, y + radius);
      s.quadraticCurveTo(x, y, x + radius, y);
      const geo = new THREE.ExtrudeGeometry(s, {
        depth,
        bevelEnabled: true,
        bevelSegments: 5,
        steps: 1,
        bevelSize: 0.055,
        bevelThickness: 0.055
      });
      geo.center();
      return geo;
    }

    const rig = new THREE.Group();
    scene.add(rig);

    // Strictly margin-framed actors: side = -1 (left gutter) or +1 (right gutter) so NOTHING enters the center reading column
    const actors = [];
    function addMarginActor(object, side, xOffset, y, z, rot, spin, bobAmp, bobPhase) {
      object.position.set(side * xOffset, y, z);
      object.rotation.set(rot[0], rot[1], rot[2]);
      rig.add(object);
      actors.push({ object, side, xOffset, baseY: y, spin, bobAmp, bobPhase });
    }

    // Hero Left Gutter: Liquid Glass Torus Knot + small companion orb parked outside text
    const knot = new THREE.Mesh(new THREE.TorusKnotGeometry(1.05, 0.27, 150, 28, 2, 3), liquidGlassMat);
    addMarginActor(knot, -1, 7.6, 2.1, -1.6, [0.35, 0.5, 0.2], [0.0020, 0.0034, 0.0007], 0.22, 0.0);

    const leftBead = new THREE.Mesh(new THREE.SphereGeometry(0.32, 36, 36), appleBlueGlassMat);
    addMarginActor(leftBead, -1, 8.9, 3.7, -2.5, [0, 0, 0], [0.002, 0.003, 0], 0.16, 1.4);

    // Hero Right Gutter: Layered Apple Silicon Compute Tiles + orbital ring
    const tileStack = new THREE.Group();
    const tileGeo = createRoundedTile(1.78, 1.78, 0.30, 0.14);
    const tileTop = new THREE.Mesh(tileGeo, liquidGlassMat);
    tileTop.position.z = 0.34;
    const tileMid = new THREE.Mesh(tileGeo, titaniumMat);
    tileMid.scale.set(0.92, 0.92, 0.85);
    const tileBot = new THREE.Mesh(tileGeo, pearlCeramicMat);
    tileBot.position.z = -0.34;
    tileBot.scale.set(0.84, 0.84, 0.8);
    const haloRing = new THREE.Mesh(new THREE.TorusGeometry(1.56, 0.048, 24, 96), appleBlueGlassMat);
    haloRing.rotation.x = Math.PI * 0.42;
    tileStack.add(tileTop, tileMid, tileBot, haloRing);
    addMarginActor(tileStack, 1, 7.7, 1.95, -1.5, [0.45, -0.52, -0.18], [0.0014, 0.0030, 0.0006], 0.20, 2.1);

    // Mid Left Gutter: Sculptural frosted capsule + sage orb
    const capsuleCluster = new THREE.Group();
    const capMesh = new THREE.Mesh(new THREE.CapsuleGeometry(0.40, 1.0, 18, 36), warmGlassMat);
    const capRing = new THREE.Mesh(new THREE.TorusGeometry(0.90, 0.04, 20, 72), titaniumMat);
    capRing.rotation.set(0.9, 0.4, 0);
    const capOrb = new THREE.Mesh(new THREE.SphereGeometry(0.30, 36, 36), sageGlassMat);
    capOrb.position.set(0.75, 0.48, 0.30);
    capsuleCluster.add(capMesh, capRing, capOrb);
    addMarginActor(capsuleCluster, -1, 7.8, -2.7, -1.8, [0.2, 0.3, -0.45], [0.0018, -0.0026, 0.001], 0.22, 3.2);

    // Mid Right Gutter: Precision dual orbital gyroscope
    const gyro = new THREE.Group();
    const outerRing = new THREE.Mesh(new THREE.TorusGeometry(1.34, 0.072, 24, 96), titaniumMat);
    const innerRing = new THREE.Mesh(new THREE.TorusGeometry(0.96, 0.056, 22, 84), liquidGlassMat);
    innerRing.rotation.set(Math.PI * 0.46, Math.PI * 0.2, 0);
    const coreSphere = new THREE.Mesh(new THREE.SphereGeometry(0.42, 40, 40), warmGlassMat);
    gyro.add(outerRing, innerRing, coreSphere);
    addMarginActor(gyro, 1, 7.9, -3.0, -2.0, [0.3, -0.35, 0.2], [0.0024, -0.0020, 0.0012], 0.22, 4.4);

    // Lower Gutters: Tactile lenses & rounded tile
    const lensGeo = new THREE.SphereGeometry(0.70, 42, 42);
    const lowerLeftLens = new THREE.Mesh(lensGeo, liquidGlassMat);
    lowerLeftLens.scale.set(1.22, 0.48, 1.22);
    addMarginActor(lowerLeftLens, -1, 7.6, -7.2, -2.2, [0.5, 0.2, 0.35], [0.0015, 0.0022, 0.0006], 0.18, 5.1);

    const lowerRightTile = new THREE.Mesh(createRoundedTile(1.42, 1.42, 0.26, 0.15), sageGlassMat);
    addMarginActor(lowerRightTile, 1, 7.7, -7.4, -2.3, [-0.4, 0.5, 0.2], [0.0018, -0.0024, 0.0009], 0.20, 1.9);

    // Gutter-only ambient pearls (never inside center reading zone)
    const smallOrbGeo = new THREE.SphereGeometry(0.20, 24, 24);
    const orbMats = [pearlCeramicMat, titaniumMat, appleBlueGlassMat, sageGlassMat];
    [
      [-1, 9.2, -0.3, -3.6], [1, 9.3, 0.2, -3.8],
      [-1, 9.0, -5.2, -4.0], [1, 9.1, -5.1, -3.8],
      [-1, 8.8, 3.8, -4.2], [1, 8.9, 3.6, -4.0]
    ].forEach((seed, idx) => {
      const orb = new THREE.Mesh(smallOrbGeo, orbMats[idx % orbMats.length]);
      addMarginActor(orb, seed[0], seed[1], seed[2], seed[3], [0, 0, 0], [0.001, 0.002, 0], 0.14, idx * 1.1);
    });

    let targetX = 0;
    let targetY = 0;
    let currentX = 0;
    let currentY = 0;
    let currentScroll = 0;

    // Mac efficiency controls: pause when hidden or narrow, cap cadence to 30fps
    const FRAME_INTERVAL_MS = 1000 / 30;
    let show3D = false;
    let isAnimating = false;
    let rafId = null;
    let lastFrameTime = 0;
    let t = 0;

    function shouldAnimate() {
      return !reducedMotion && show3D && !document.hidden;
    }

    function stopLoop() {
      if (rafId !== null) {
        cancelAnimationFrame(rafId);
        rafId = null;
      }
      isAnimating = false;
      lastFrameTime = 0;
    }

    function startLoop() {
      if (isAnimating || !shouldAnimate()) {
        return;
      }
      isAnimating = true;
      lastFrameTime = 0;
      rafId = requestAnimationFrame(animate);
    }

    function syncLoopState() {
      if (shouldAnimate()) {
        startLoop();
      } else {
        stopLoop();
        if (reducedMotion && show3D && !document.hidden) {
          renderer.render(scene, camera);
        }
      }
    }

    window.addEventListener('pointermove', (e) => {
      if (!show3D || document.hidden) return;
      targetX = ((e.clientX / Math.max(window.innerWidth, 1)) - 0.5) * 0.7;
      targetY = -((e.clientY / Math.max(window.innerHeight, 1)) - 0.5) * 0.55;
    }, { passive: true });

    const layoutMargins = () => {
      const w = window.innerWidth;
      const h = window.innerHeight;
      show3D = w >= 1060;
      canvas.style.opacity = show3D ? '1' : '0';

      if (show3D) {
        camera.aspect = w / h;
        camera.updateProjectionMatrix();
        renderer.setSize(w, h);

        // Keep a clean central reading corridor regardless of viewport width
        const vFovRad = (camera.fov * Math.PI) / 180;
        const visibleH = 2 * Math.tan(vFovRad / 2) * camera.position.z;
        const visibleW = visibleH * camera.aspect;
        const safeMinX = Math.max(6.9, visibleW * 0.39);
        for (const a of actors) {
          const offsetRatio = a.xOffset / 7.6;
          a.object.position.x = a.side * (safeMinX * Math.min(offsetRatio, 1.18));
        }
      }

      syncLoopState();
    };

    function animate(now) {
      if (!shouldAnimate()) {
        stopLoop();
        return;
      }

      rafId = requestAnimationFrame(animate);

      if (lastFrameTime !== 0 && (now - lastFrameTime) < FRAME_INTERVAL_MS) {
        return;
      }

      const dtSeconds = lastFrameTime === 0
        ? (1 / 30)
        : Math.min((now - lastFrameTime) / 1000, 0.1);
      lastFrameTime = now;

      // Normalize animation speed relative to 60Hz baseline so 30fps/60Hz/120Hz ProMotion look identical
      const step60 = dtSeconds * 60;
      const pointerEase = 1 - Math.pow(1 - 0.045, step60);
      const scrollEase = 1 - Math.pow(1 - 0.06, step60);

      t += 0.011 * step60;
      currentX += (targetX - currentX) * pointerEase;
      currentY += (targetY - currentY) * pointerEase;

      const maxScroll = Math.max(document.documentElement.scrollHeight - window.innerHeight, 1);
      const scrollNorm = Math.min(Math.max(window.scrollY / maxScroll, 0), 1);
      currentScroll += (scrollNorm - currentScroll) * scrollEase;

      rig.position.x = currentX * 0.28;
      rig.position.y = currentY * 0.35 + currentScroll * 6.5;
      rig.rotation.y = currentX * 0.04;
      rig.rotation.x = -currentY * 0.03;

      keyLight.position.x = 7 + currentX * 3.0;
      keyLight.position.y = 10 + currentY * 2.2;

      for (const a of actors) {
        a.object.rotation.x += a.spin[0] * step60;
        a.object.rotation.y += a.spin[1] * step60;
        a.object.rotation.z += a.spin[2] * step60;
        a.object.position.y = a.baseY + Math.sin(t + a.bobPhase) * a.bobAmp;
      }

      renderer.render(scene, camera);
    }

    window.addEventListener('resize', layoutMargins, { passive: true });
    document.addEventListener('visibilitychange', syncLoopState);
    if (typeof reducedMotionQuery.addEventListener === 'function') {
      reducedMotionQuery.addEventListener('change', (event) => {
        reducedMotion = event.matches;
        syncLoopState();
      });
    }

    layoutMargins();
  } catch (_) {
    // Gracefully fall back to the warm eggshell CSS gradient if WebGL is unavailable.
  }
}
