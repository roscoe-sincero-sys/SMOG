// SMOG sign-in backdrop: a stepped stone quarry (surface mine) built and animated entirely in code.
// Plain WebGL2, no libraries, no image assets. Everything is procedural: the benched pit, haul ramps, rubble, stockpiles,
// forest, sky, the excavator, two haul trucks running a load-haul-dump cycle and a crushing plant with running conveyors.
// Loaded as a separate file because the CSP is script-src 'self' (no inline script).
(function () {
    'use strict';

    var canvas = document.getElementById('quarry-scene');
    if (!canvas) return;
    var root = canvas.closest('.smog-quarry') || canvas.parentNode;
    var toggle = document.getElementById('quarry-toggle');
    var caption = document.getElementById('quarry-caption');

    // ------------------------------------------------------------------------------------------------------------
    // Small math library (column-major 4x4 matrices, as GL expects)
    // ------------------------------------------------------------------------------------------------------------
    function m4() { var m = new Float32Array(16); m[0] = m[5] = m[10] = m[15] = 1; return m; }
    function mul(a, b) {
        var o = new Float32Array(16);
        for (var c = 0; c < 4; c++) for (var r = 0; r < 4; r++) {
            o[c * 4 + r] = a[r] * b[c * 4] + a[4 + r] * b[c * 4 + 1] + a[8 + r] * b[c * 4 + 2] + a[12 + r] * b[c * 4 + 3];
        }
        return o;
    }
    function T(x, y, z) { var m = m4(); m[12] = x; m[13] = y; m[14] = z; return m; }
    function S(x, y, z) { var m = m4(); m[0] = x; m[5] = y; m[10] = z; return m; }
    function RY(a) { var m = m4(), c = Math.cos(a), s = Math.sin(a); m[0] = c; m[2] = -s; m[8] = s; m[10] = c; return m; }
    function RZ(a) { var m = m4(), c = Math.cos(a), s = Math.sin(a); m[0] = c; m[1] = s; m[4] = -s; m[5] = c; return m; }
    function RX(a) { var m = m4(), c = Math.cos(a), s = Math.sin(a); m[5] = c; m[6] = s; m[9] = -s; m[10] = c; return m; }
    function chain() { var m = arguments[0]; for (var i = 1; i < arguments.length; i++) m = mul(m, arguments[i]); return m; }
    function perspective(fovy, aspect, n, f) {
        var t = 1 / Math.tan(fovy / 2), m = new Float32Array(16);
        m[0] = t / aspect; m[5] = t; m[10] = (f + n) / (n - f); m[11] = -1; m[14] = 2 * f * n / (n - f); return m;
    }
    function ortho(l, r, b, t, n, f) {
        var m = m4();
        m[0] = 2 / (r - l); m[5] = 2 / (t - b); m[10] = -2 / (f - n);
        m[12] = -(r + l) / (r - l); m[13] = -(t + b) / (t - b); m[14] = -(f + n) / (f - n); return m;
    }
    function norm3(v) { var l = Math.hypot(v[0], v[1], v[2]) || 1; return [v[0] / l, v[1] / l, v[2] / l]; }
    function cross(a, b) { return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]; }
    function lookAt(e, c, up) {
        var z = norm3([e[0] - c[0], e[1] - c[1], e[2] - c[2]]), x = norm3(cross(up, z)), y = cross(z, x), m = m4();
        m[0] = x[0]; m[4] = x[1]; m[8] = x[2]; m[1] = y[0]; m[5] = y[1]; m[9] = y[2]; m[2] = z[0]; m[6] = z[1]; m[10] = z[2];
        m[12] = -(x[0] * e[0] + x[1] * e[1] + x[2] * e[2]);
        m[13] = -(y[0] * e[0] + y[1] * e[1] + y[2] * e[2]);
        m[14] = -(z[0] * e[0] + z[1] * e[1] + z[2] * e[2]);
        return m;
    }
    function invert(m) {
        var inv = new Float32Array(16), i;
        inv[0] = m[5] * m[10] * m[15] - m[5] * m[11] * m[14] - m[9] * m[6] * m[15] + m[9] * m[7] * m[14] + m[13] * m[6] * m[11] - m[13] * m[7] * m[10];
        inv[4] = -m[4] * m[10] * m[15] + m[4] * m[11] * m[14] + m[8] * m[6] * m[15] - m[8] * m[7] * m[14] - m[12] * m[6] * m[11] + m[12] * m[7] * m[10];
        inv[8] = m[4] * m[9] * m[15] - m[4] * m[11] * m[13] - m[8] * m[5] * m[15] + m[8] * m[7] * m[13] + m[12] * m[5] * m[11] - m[12] * m[7] * m[9];
        inv[12] = -m[4] * m[9] * m[14] + m[4] * m[10] * m[13] + m[8] * m[5] * m[14] - m[8] * m[6] * m[13] - m[12] * m[5] * m[10] + m[12] * m[6] * m[9];
        inv[1] = -m[1] * m[10] * m[15] + m[1] * m[11] * m[14] + m[9] * m[2] * m[15] - m[9] * m[3] * m[14] - m[13] * m[2] * m[11] + m[13] * m[3] * m[10];
        inv[5] = m[0] * m[10] * m[15] - m[0] * m[11] * m[14] - m[8] * m[2] * m[15] + m[8] * m[3] * m[14] + m[12] * m[2] * m[11] - m[12] * m[3] * m[10];
        inv[9] = -m[0] * m[9] * m[15] + m[0] * m[11] * m[13] + m[8] * m[1] * m[15] - m[8] * m[3] * m[13] - m[12] * m[1] * m[11] + m[12] * m[3] * m[9];
        inv[13] = m[0] * m[9] * m[14] - m[0] * m[10] * m[13] - m[8] * m[1] * m[14] + m[8] * m[2] * m[13] + m[12] * m[1] * m[10] - m[12] * m[2] * m[9];
        inv[2] = m[1] * m[6] * m[15] - m[1] * m[7] * m[14] - m[5] * m[2] * m[15] + m[5] * m[3] * m[14] + m[13] * m[2] * m[7] - m[13] * m[3] * m[6];
        inv[6] = -m[0] * m[6] * m[15] + m[0] * m[7] * m[14] + m[4] * m[2] * m[15] - m[4] * m[3] * m[14] - m[12] * m[2] * m[7] + m[12] * m[3] * m[6];
        inv[10] = m[0] * m[5] * m[15] - m[0] * m[7] * m[13] - m[4] * m[1] * m[15] + m[4] * m[3] * m[13] + m[12] * m[1] * m[7] - m[12] * m[3] * m[5];
        inv[14] = -m[0] * m[5] * m[14] + m[0] * m[6] * m[13] + m[4] * m[1] * m[14] - m[4] * m[2] * m[13] - m[12] * m[1] * m[6] + m[12] * m[2] * m[5];
        inv[3] = -m[1] * m[6] * m[11] + m[1] * m[7] * m[10] + m[5] * m[2] * m[11] - m[5] * m[3] * m[10] - m[9] * m[2] * m[7] + m[9] * m[3] * m[6];
        inv[7] = m[0] * m[6] * m[11] - m[0] * m[7] * m[10] - m[4] * m[2] * m[11] + m[4] * m[3] * m[10] + m[8] * m[2] * m[7] - m[8] * m[3] * m[6];
        inv[11] = -m[0] * m[5] * m[11] + m[0] * m[7] * m[9] + m[4] * m[1] * m[11] - m[4] * m[3] * m[9] - m[8] * m[1] * m[7] + m[8] * m[3] * m[5];
        inv[15] = m[0] * m[5] * m[10] - m[0] * m[6] * m[9] - m[4] * m[1] * m[10] + m[4] * m[2] * m[9] + m[8] * m[1] * m[6] - m[8] * m[2] * m[5];
        var det = m[0] * inv[0] + m[1] * inv[4] + m[2] * inv[8] + m[3] * inv[12];
        det = det ? 1 / det : 0;
        for (i = 0; i < 16; i++) inv[i] *= det;
        return inv;
    }
    function xform(m, x, y, z) {
        return [m[0] * x + m[4] * y + m[8] * z + m[12], m[1] * x + m[5] * y + m[9] * z + m[13], m[2] * x + m[6] * y + m[10] * z + m[14]];
    }
    function smoothstep(a, b, x) { var t = Math.min(Math.max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t); }
    function clamp(x, a, b) { return x < a ? a : x > b ? b : x; }
    function lerp(a, b, t) { return a + (b - a) * t; }

    // Deterministic value noise, so the quarry is the same on every visit.
    function hash(ix, iz) {
        var h = (Math.imul(ix, 374761393) + Math.imul(iz, 668265263)) | 0;
        h = Math.imul(h ^ (h >>> 13), 1274126177);
        h ^= h >>> 16;
        return (h >>> 0) / 4294967296;
    }
    function vnoise(x, z) {
        var ix = Math.floor(x), iz = Math.floor(z), fx = x - ix, fz = z - iz;
        fx = fx * fx * (3 - 2 * fx); fz = fz * fz * (3 - 2 * fz);
        var a = hash(ix, iz), b = hash(ix + 1, iz), c = hash(ix, iz + 1), d = hash(ix + 1, iz + 1);
        return a + (b - a) * fx + (c - a) * fz + (a - b - c + d) * fx * fz;
    }
    function fbm(x, z, oct) {
        var s = 0, amp = 0.5, n = 0;
        for (var i = 0; i < oct; i++) { s += amp * (vnoise(x, z) * 2 - 1); n += amp; amp *= 0.5; x = x * 2.03 + 17.3; z = z * 2.03 - 9.1; }
        return s / n;
    }
    var seed = 1;
    function rand() { seed = (Math.imul(seed, 1664525) + 1013904223) | 0; return (seed >>> 0) / 4294967296; }

    // ------------------------------------------------------------------------------------------------------------
    // The quarry: an elongated pit with four benches (vertical faces and flat ledges). The benches spiral by one level
    // over two sectors of the rim, which turns every ledge into a haul ramp, as in a working quarry.
    // ------------------------------------------------------------------------------------------------------------
    var RXP = 105, RZP = 65;                  // pit floor half-axes (m)
    var NB = 4, BH = 10.5, LW = 8.5, FW = 2.4;   // benches, bench height, ledge width, face run
    var BP = LW + FW;                         // one bench period
    var CAM = [-74, 0, -116];                 // camera stands on the south-west rim
    var EXC = [-8, 0, 41];                    // excavator, loading at the rubble below the north face
    // blasted rock piles at the toe of the face: x, z, half-depth, height, stretch along the wall
    var MOUNDS = [[-14, 59, 12, 5, 0.42], [-92, 2, 8, 3.2, 0.55], [-70, 38, 6, 2.4, 0.6]];
    var MOUND = MOUNDS[0];
    // rocky outcrops just in front of the viewer, which frame the bottom of the view: x, z, top height, radius
    var KNOLLS = [[-83, -100, 52.5, 14], [-55, -106, 49.5, 11], [-68, -102, 47, 7]];
    var PILES = [[58, 43, 12, 10], [45, -35, 12, 8], [91, 3, 8, 6.5], [70, -36, 7, 4.5]];
    var PI = Math.PI;

    function ellipseD(x, z) {
        var k0 = Math.hypot(x / RXP, z / RZP), k1 = Math.hypot(x / (RXP * RXP), z / (RZP * RZP));
        return k0 * (k0 - 1) / k1;
    }
    function rampShift(x, z) {
        var t = Math.atan2(z / RZP, x / RXP) + PI / 2;
        if (t < 0) t += 2 * PI;
        // one ramp climbs the west wall; the other drops back down the south-east wall
        return t < PI ? 1 - smoothstep(0.03 * PI, 0.32 * PI, t) : smoothstep(1.05 * PI, 1.42 * PI, t);
    }

    // Returns height and material weights at (x, z).
    var S0 = { knoll: 0, h: 0, base: 0, forest: 0, pile: 0, rubble: 0, ledge: -1, carpet: 0, out: 0, face: 0, inside: 0 };
    function sample(x, z) {
        var o = S0;
        var wx = x + 10 * fbm(x * 0.011, z * 0.011, 3), wz = z + 10 * fbm(x * 0.011 + 31.7, z * 0.011 - 11.2, 3);
        var d0 = ellipseD(wx, wz), f = rampShift(wx, wz);
        var jag = 1.6 * fbm(x * 0.07, z * 0.07, 3) + 0.7 * fbm(x * 0.33, z * 0.33, 2);
        var d = d0 - f * BP + jag;
        var rim = NB * BP;
        var h, ledge = -1, face = 0, rubble = 0;
        o.inside = d < rim ? 1 : 0;
        if (d < 0) {
            h = 0.25 * fbm(x * 0.05, z * 0.05, 3) + 0.08 * fbm(x * 0.6, z * 0.6, 2);
            var toe = smoothstep(-9, 0, d) * (0.4 + 0.6 * vnoise(x * 0.12, z * 0.12));
            if (toe > 0) { h += toe * (1.4 + 1.6 * vnoise(x * 0.9, z * 0.9)); rubble = toe; }
            ledge = 2;
        } else if (d < rim) {
            var k = Math.floor(d / BP), fr = d - k * BP;
            if (fr < FW) {
                var u = fr / FW;
                u = u * u * (3 - 2 * u);
                h = (k + u) * BH + 1.1 * fbm(x * 0.21, z * 0.21 + k * 7.1, 3) * Math.sin(u * PI);
                face = 1;
            } else {
                h = (k + 1) * BH + 0.18 * fbm(x * 0.08, z * 0.08, 2);
                ledge = (fr - FW) / LW;
                var tal = smoothstep(0.62, 1.0, ledge) * (0.35 + 0.65 * vnoise(x * 0.1 + k, z * 0.1));
                if (k + 1 < NB && tal > 0) { h += tal * (1.6 + 1.4 * vnoise(x * 0.8, z * 0.8)); rubble = tal; }
                var lip = smoothstep(0.12, 0.0, ledge);
                h += lip * 0.6 * vnoise(x * 0.4, z * 0.4);
            }
        } else {
            var out = d - rim;
            h = NB * BH + 2.5 * smoothstep(0, 25, out) + out * 0.05;
            h += smoothstep(20, 160, out) * 30 * (fbm(x * 0.006, z * 0.006, 4) * 0.5 + 0.5);
            h += smoothstep(80, 700, out) * 90 * (fbm(x * 0.0021 + 3.3, z * 0.0021, 4) * 0.5 + 0.55);
            h += 40 * smoothstep(250, 1100, z) * (1 - smoothstep(-100, 500, x)) + 0.6 * fbm(x * 0.15, z * 0.15, 2);
            h -= 45 * smoothstep(150, 900, x) * smoothstep(60, 300, out);
            o.out = out;
        }
        // blasted rock piles below the faces; the excavator works the biggest one
        for (var mi = 0; mi < MOUNDS.length; mi++) {
            var M0 = MOUNDS[mi], md = Math.hypot((x - M0[0]) * M0[4], z - M0[1]);
            if (md < M0[2]) {
                var mm = 1 - md / M0[2];
                h += M0[3] * Math.pow(mm, 1.2) * (0.75 + 0.5 * vnoise(x * 0.45, z * 0.45));
                rubble = Math.max(rubble, smoothstep(0, 0.25, mm));
            }
        }
        // rocky outcrops at the viewpoint
        var knoll = 0;
        for (var ki = 0; ki < KNOLLS.length; ki++) {
            var K = KNOLLS[ki], kd = Math.hypot(x - K[0], z - K[1]) / K[3];
            if (kd < 1.6) {
                var kh = K[2] - 7 * kd * kd + 1.8 * fbm(x * 0.18, z * 0.18, 3) + 0.25 * fbm(x * 0.7, z * 0.7, 2);
                if (kh > h) { knoll = Math.max(knoll, smoothstep(0, 1.5, kh - h)); h = kh; }
            }
        }
        // stockpiles of crushed stone
        var pile = 0;
        for (var i = 0; i < PILES.length; i++) {
            var p = PILES[i], pd = Math.hypot(x - p[0], z - p[1]) / p[2];
            if (pd < 1.15) {
                var v = 1 - pd;
                var ph = v > 0 ? p[3] * (v < 0.82 ? v / 0.82 * (1 - 0.06 * (1 - v / 0.82)) : 1 - 0.5 * Math.pow((v - 0.82) / 0.18, 2) * 0.12) : 0;
                ph += 0.12 * vnoise(x * 1.3, z * 1.3) * (v > 0 ? 1 : 0);
                h += Math.max(ph, 0);
                pile = Math.max(pile, smoothstep(-0.12, 0.04, v));
            }
        }
        // forest on the undisturbed ground beyond the rim, with a clearing where the viewer stands
        var forest = 0, carpet = 0;
        if (d >= rim) {
            var dF = d - rim + 6 * fbm(x * 0.04, z * 0.04, 2);
            var cd = Math.hypot(x - CAM[0], z - CAM[2]);
            forest = smoothstep(9, 16, dF) * smoothstep(55, 95, cd);
            carpet = forest * smoothstep(55, 120, dF);
        }
        o.base = h;
        o.h = h + carpet * (14 + 3 * vnoise(x * 0.06, z * 0.06));
        o.forest = forest; o.carpet = carpet; o.pile = pile; o.rubble = rubble; o.knoll = knoll; o.ledge = ledge; o.face = face;
        return o;
    }
    function groundAt(x, z) { return sample(x, z).base; }

    // ------------------------------------------------------------------------------------------------------------
    // Haul-truck route on the pit floor: load at the excavator, drive east, reverse into the crusher hopper, dump,
    // and come back round the south side of the floor.
    // ------------------------------------------------------------------------------------------------------------
    function spline(ctrl, step) {
        var pts = [];
        for (var i = 1; i < ctrl.length - 2; i++) {
            var p0 = ctrl[i - 1], p1 = ctrl[i], p2 = ctrl[i + 1], p3 = ctrl[i + 2];
            var segLen = Math.hypot(p2[0] - p1[0], p2[1] - p1[1]), n = Math.max(2, Math.ceil(segLen / step));
            for (var j = 0; j < n; j++) {
                var t = j / n, t2 = t * t, t3 = t2 * t;
                pts.push([
                    0.5 * (2 * p1[0] + (-p0[0] + p2[0]) * t + (2 * p0[0] - 5 * p1[0] + 4 * p2[0] - p3[0]) * t2 + (-p0[0] + 3 * p1[0] - 3 * p2[0] + p3[0]) * t3),
                    0.5 * (2 * p1[1] + (-p0[1] + p2[1]) * t + (2 * p0[1] - 5 * p1[1] + 4 * p2[1] - p3[1]) * t2 + (-p0[1] + 3 * p1[1] - 3 * p2[1] + p3[1]) * t3)
                ]);
            }
        }
        pts.push(ctrl[ctrl.length - 2].slice());
        var len = [0];
        for (var k = 1; k < pts.length; k++) len.push(len[k - 1] + Math.hypot(pts[k][0] - pts[k - 1][0], pts[k][1] - pts[k - 1][1]));
        return { pts: pts, len: len, total: len[len.length - 1] };
    }
    function along(path, s) {
        s = clamp(s, 0, path.total);
        var lo = 0, hi = path.len.length - 1;
        while (hi - lo > 1) { var mid = (lo + hi) >> 1; if (path.len[mid] <= s) lo = mid; else hi = mid; }
        var a = path.pts[lo], b = path.pts[hi], seg = path.len[hi] - path.len[lo] || 1, t = (s - path.len[lo]) / seg;
        return { x: lerp(a[0], b[0], t), z: lerp(a[1], b[1], t), dx: (b[0] - a[0]) / seg, dz: (b[1] - a[1]) / seg };
    }
    var LOAD = [-3, 31.5], PREV = [-22, 25], NEXT = [26, 29.5], REV_A = [40, 9], HOPPER_B = [61, 10];
    var route1 = spline([PREV, LOAD, NEXT, [42, 26], [54, 20], [58, 13], [51, 9.6], REV_A, [32, 8.8]], 1.5);
    var route2 = spline([[32, 8.8], REV_A, HOPPER_B, [71, 10.2]], 1.0);
    var route3 = spline([[71, 10.2], HOPPER_B, [46, 2], [28, -13], [3, -21], [-24, -14], [-33, 6], PREV, LOAD, NEXT], 1.5);

    // ------------------------------------------------------------------------------------------------------------
    // GL setup
    // ------------------------------------------------------------------------------------------------------------
    var gl = canvas.getContext('webgl2', { antialias: true, alpha: false, depth: true, powerPreference: 'default', preserveDrawingBuffer: false });
    if (!gl) { root.classList.add('smog-quarry--unsupported'); return; }

    var COMMON = [
        '#version 300 es',
        'precision highp float;',
        'uniform vec3 uCam; uniform vec3 uSunDir; uniform float uTime;',
        'float hash3(vec3 p){ p = fract(p * 0.3183099 + vec3(0.71, 0.113, 0.419)); p *= 17.0; return fract(p.x * p.y * p.z * (p.x + p.y + p.z)); }',
        'float noise3(vec3 x){ vec3 i = floor(x); vec3 f = fract(x); f = f * f * (3.0 - 2.0 * f);',
        '  return mix(mix(mix(hash3(i), hash3(i + vec3(1,0,0)), f.x), mix(hash3(i + vec3(0,1,0)), hash3(i + vec3(1,1,0)), f.x), f.y),',
        '             mix(mix(hash3(i + vec3(0,0,1)), hash3(i + vec3(1,0,1)), f.x), mix(hash3(i + vec3(0,1,1)), hash3(i + vec3(1,1,1)), f.x), f.y), f.z); }',
        'float fbm3(vec3 p){ float s = 0.0, a = 0.5; for (int i = 0; i < 4; i++){ s += a * noise3(p); p = p * 2.07 + vec3(13.1, 7.7, 3.3); a *= 0.5; } return s / 0.9375; }',
        'vec3 skyColor(vec3 d){',
        '  float y = max(d.y, 0.0);',
        '  vec3 zen = vec3(0.16, 0.34, 0.78), hor = vec3(0.66, 0.78, 0.92);',
        '  vec3 c = mix(hor, zen, pow(y, 0.55));',
        '  float sd = max(dot(d, uSunDir), 0.0);',
        '  c += vec3(1.0, 0.9, 0.7) * (pow(sd, 600.0) * 40.0 + pow(sd, 8.0) * 0.25);',
        '  return c * 1.25; }',
        'vec3 hazeColor(vec3 d){ return mix(vec3(0.70, 0.79, 0.90), vec3(0.85, 0.85, 0.80), pow(max(dot(d, uSunDir), 0.0), 4.0) * 0.4) * 1.2; }',
        'vec3 applyFog(vec3 c, vec3 P){ vec3 v = P - uCam; float d = length(v); float f = 1.0 - exp(-max(d - 60.0, 0.0) * 0.00062);',
        '  f = clamp(f, 0.0, 0.88); return mix(c, hazeColor(v / d), f); }',
        'vec3 tonemap(vec3 x){ x *= 0.72; vec3 c = clamp((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), 0.0, 1.0); return pow(c, vec3(1.0 / 2.2)); }',
        'vec3 srgb(vec3 c){ return pow(c, vec3(2.2)); }'
    ].join('\n');
    var FRAG_COMMON = [
        'vec3 bumpN(vec3 N, vec3 P, float h, float k){',
        '  vec3 dpx = dFdx(P), dpy = dFdy(P); float hx = dFdx(h), hy = dFdy(h);',
        '  vec3 r1 = cross(dpy, N), r2 = cross(N, dpx); float det = dot(dpx, r1);',
        '  vec3 g = sign(det) * (hx * r1 + hy * r2); return normalize(abs(det) * N - k * g); }'
    ].join('\n');

    var LIGHTING = [
        'uniform highp sampler2DShadow uShadowS; uniform highp sampler2DShadow uShadowD;',
        'uniform mat4 uLightS; uniform mat4 uLightD;',
        'float shadowTap(highp sampler2DShadow m, mat4 L, vec3 P, float bias, float texel){',
        '  vec4 q = L * vec4(P, 1.0); vec3 c = q.xyz / q.w * 0.5 + 0.5;',
        '  if (c.x < 0.0 || c.y < 0.0 || c.x > 1.0 || c.y > 1.0 || c.z > 1.0) return 1.0;',
        '  float s = 0.0; c.z -= bias;',
        '  for (int i = -1; i <= 1; i++) for (int j = -1; j <= 1; j++) s += texture(m, vec3(c.xy + vec2(i, j) * texel, c.z));',
        '  return s / 9.0; }',
        'float shadowAt(vec3 P, vec3 N){',
        '  vec3 Q = P + N * 0.15;',
        '  return min(shadowTap(uShadowS, uLightS, Q, 0.0006, 1.0 / 4096.0), shadowTap(uShadowD, uLightD, Q, 0.0008, 1.0 / 2048.0)); }',
        'vec3 sunCol(){ return vec3(1.0, 0.95, 0.86) * 2.3; }',
        'vec3 ambient(vec3 N){ return mix(vec3(0.22, 0.21, 0.18), vec3(0.36, 0.45, 0.62), 0.5 + 0.5 * N.y) * 0.8; }'
    ].join('\n');

    function compile(type, src) {
        var s = gl.createShader(type);
        gl.shaderSource(s, src); gl.compileShader(s);
        if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s) + '\n' + src.split('\n').map(function (l, i) { return (i + 1) + ': ' + l; }).join('\n'));
        return s;
    }
    function program(vs, fs, defs) {
        var head = COMMON + '\n' + (defs || '') + '\n';
        var p = gl.createProgram();
        gl.attachShader(p, compile(gl.VERTEX_SHADER, head + vs));
        gl.attachShader(p, compile(gl.FRAGMENT_SHADER, head + FRAG_COMMON + '\n' + fs));
        gl.linkProgram(p);
        if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(p));
        var u = {}, n = gl.getProgramParameter(p, gl.ACTIVE_UNIFORMS);
        for (var i = 0; i < n; i++) { var info = gl.getActiveUniform(p, i); u[info.name] = gl.getUniformLocation(p, info.name); }
        return { p: p, u: u };
    }
    var SHADOW_FS = 'out vec4 o; void main(){ o = vec4(1.0); }';

    // ---- Terrain ------------------------------------------------------------------------------------------------
    var TERRAIN_VS = [
        'layout(location=0) in vec3 aP; layout(location=1) in vec3 aN; layout(location=2) in vec4 aM1; layout(location=3) in vec4 aM2; layout(location=4) in vec2 aLat;',
        'uniform mat4 uVP; out vec3 vP; out vec3 vN; out vec4 vM1; out vec4 vM2; out vec2 vLat;',
        'void main(){ vP = aP; vN = aN; vM1 = aM1; vM2 = aM2; vLat = aLat; gl_Position = uVP * vec4(aP, 1.0); }'
    ].join('\n');
    var TERRAIN_FS = LIGHTING + '\n' + [
        'in vec3 vP; in vec3 vN; in vec4 vM1; in vec4 vM2; in vec2 vLat; out vec4 o;',
        'void main(){',
        '  vec3 N = normalize(vN); vec3 P = vP;',
        '  float forest = vM1.x, pile = vM1.y, rubble = vM1.z, ao = vM1.w, road = vM2.x, ledge = vM2.y, carpet = vM2.w;',
        '  float dist = length(P - uCam);',
        '  float steep = smoothstep(0.30, 0.62, 1.0 - N.y);',
        // rock faces: fresh grey with ochre iron staining, darker vertical joints and seepage streaks
        '  float big = fbm3(P * vec3(0.035, 0.05, 0.035));',
        '  float joints = noise3(P * vec3(0.55, 0.06, 0.55));',
        '  float blocks = noise3(floor(P * vec3(0.45, 0.32, 0.45)) + 0.5);',
        '  float fine = noise3(P * 1.3);',
        '  vec3 rock = mix(vec3(0.54, 0.54, 0.52), vec3(0.62, 0.52, 0.38), smoothstep(0.42, 0.78, big));',
        '  rock = mix(rock, vec3(0.46, 0.47, 0.47), smoothstep(0.45, 0.7, blocks) * 0.6);',
        '  rock = mix(rock, vec3(0.30, 0.30, 0.29), smoothstep(0.62, 0.9, joints) * 0.65);',
        '  rock = mix(rock, vec3(0.74, 0.58, 0.36), smoothstep(0.72, 0.9, noise3(P * vec3(0.12, 0.03, 0.12))) * 0.6);',
        '  rock *= 0.88 + 0.2 * fine;',
        '  float hRock = 0.6 * fbm3(P * vec3(0.3, 0.12, 0.3)) + 0.35 * joints + 0.1 * fine;',
        // dusty bench and floor surfaces, worn darker and smoother along the haul roads
        '  float dn = fbm3(P * vec3(0.06, 0.2, 0.06));',
        '  vec3 dust = mix(vec3(0.50, 0.48, 0.45), vec3(0.58, 0.56, 0.52), dn);',
        '  float big2 = fbm3(P * vec3(0.012, 0.0, 0.012));',
        '  dust = mix(dust, vec3(0.47, 0.43, 0.37), smoothstep(0.55, 0.8, big2) * 0.5);',
        '  dust = mix(dust, vec3(0.62, 0.61, 0.58), smoothstep(0.45, 0.2, big2) * 0.4);',
        '  dust = mix(dust, vec3(0.55, 0.53, 0.50), smoothstep(0.55, 0.85, noise3(P * 0.9)) * 0.35);',
        '  dust *= 0.92 + 0.12 * fine;',
        '  float track = (ledge >= 0.0 && ledge <= 1.0) ? smoothstep(0.15, 0.35, ledge) * smoothstep(0.85, 0.6, ledge) : road;',
        '  track = max(track, road);',
        '  float la = abs(vLat.x + 0.6 * sin(P.x * 0.05 + P.z * 0.04));',
        '  float ruts = (exp(-pow((la - 1.9) / 0.5, 2.0)) + 0.6 * exp(-pow((la - 4.3) / 0.6, 2.0)) + 0.4 * exp(-pow((la - 0.4) / 0.4, 2.0))) * road;',
        '  ruts *= 0.6 + 0.4 * noise3(P * vec3(0.3, 0.0, 0.3));',
        '  dust = mix(dust, vec3(0.47, 0.45, 0.42), track * 0.25);',
        '  dust = mix(dust, vec3(0.40, 0.385, 0.36), clamp(ruts, 0.0, 1.0) * 0.55);',
        '  float hDust = 0.15 * fine * (1.0 - track);',
        // blasted rubble
        '  float rb = noise3(floor(P * 1.1) + 0.5); float rbs = noise3(P * 1.6);',
        '  vec3 rub = mix(vec3(0.52, 0.52, 0.50), vec3(0.72, 0.71, 0.68), rb);',
        '  rub = mix(rub, vec3(0.62, 0.52, 0.40), smoothstep(0.75, 0.95, noise3(floor(P * 1.1) + 7.0)) * 0.6);',
        '  rub *= 0.75 + 0.35 * rbs;',
        '  float hRub = rbs * 0.8 + noise3(P * 0.7) * 0.6;',
        // crushed-stone stockpiles
        '  float gr = noise3(P * 5.0);',
        '  vec3 grav = mix(vec3(0.43, 0.43, 0.43), vec3(0.58, 0.58, 0.57), gr) * (0.9 + 0.15 * noise3(P * 0.6));',
        '  float hGrav = gr * 0.25;',
        // forest canopy seen from above, and the grass and soil at the rim
        '  float crowns = noise3(P * 0.22); float leaves = noise3(P * 0.9);',
        '  vec3 green = mix(vec3(0.06, 0.13, 0.03), vec3(0.20, 0.34, 0.08), smoothstep(0.25, 0.85, crowns));',
        '  green = mix(green, vec3(0.20, 0.30, 0.10), smoothstep(0.7, 0.95, noise3(P * 0.05)) * 0.35);',
        '  float fc = clamp(1.0 - dist / 900.0, 0.35, 1.0);',
        '  green *= mix(0.78, 0.55 + 0.6 * smoothstep(0.15, 0.6, crowns) * (0.8 + 0.3 * leaves), fc);',
        '  float hGreen = crowns * 2.2 + leaves * 0.6;',
        '  vec3 soil = mix(vec3(0.46, 0.40, 0.30), vec3(0.38, 0.44, 0.22), smoothstep(0.35, 0.7, fbm3(P * 0.08)));',
        // mix materials
        '  vec3 alb = dust; float hb = hDust; float bk = 0.5;',
        '  float outside = vM2.z;',
        '  alb = mix(alb, soil, outside); ',
        '  alb = mix(alb, rock, steep); hb = mix(hb, hRock, steep); bk = mix(bk, 1.2, steep);',
        '  alb = mix(alb, rub, rubble * (1.0 - steep * 0.5)); hb = mix(hb, hRub, rubble); bk = mix(bk, 0.9, rubble);',
        '  alb = mix(alb, grav, pile); hb = mix(hb, hGrav, pile); bk = mix(bk, 0.6, pile);',
        '  alb = mix(alb, green, forest); hb = mix(hb, hGreen, forest); bk = mix(bk, 1.6, forest);',
        // weathered outcrop at the viewpoint: grey rock, ochre staining, lichen, soil and grass in the hollows
        '  float kn = vLat.y;',
        '  if (kn > 0.0) {',
        '    float k1 = fbm3(P * 0.35), k2 = noise3(P * 1.7), k3 = noise3(P * 6.0);',
        '    vec3 kr = mix(vec3(0.50, 0.50, 0.48), vec3(0.64, 0.62, 0.58), k1);',
        '    kr = mix(kr, vec3(0.60, 0.47, 0.32), smoothstep(0.55, 0.8, noise3(P * 0.22)) * 0.6);',
        '    kr = mix(kr, vec3(0.40, 0.42, 0.34), smoothstep(0.62, 0.85, k2) * 0.45);',
        '    kr *= 0.85 + 0.25 * k3;',
        '    float hollow = smoothstep(0.55, 0.95, N.y) * smoothstep(0.45, 0.7, noise3(P * 0.4));',
        '    kr = mix(kr, mix(vec3(0.36, 0.30, 0.22), vec3(0.28, 0.36, 0.14), k2), hollow * 0.8);',
        '    alb = mix(alb, kr, kn); hb = mix(hb, k1 * 1.4 + k2 * 0.35 + k3 * 0.08, kn); bk = mix(bk, 1.0, kn);',
        '  }',
        '  bk *= clamp(1.0 - dist / 600.0, 0.0, 1.0);',
        '  N = bumpN(N, P, hb, bk);',
        '  alb = srgb(alb);',
        '  float sh = shadowAt(P, normalize(vN));',
        '  float ndl = max(dot(N, uSunDir), 0.0);',
        '  ao *= mix(1.0, 0.75 + 0.25 * smoothstep(0.3, 0.7, hb), kn);',
        '  float cav = mix(1.0, 0.55 + 0.45 * smoothstep(0.2, 0.7, crowns), forest);',
        '  vec3 col = alb * (sunCol() * ndl * sh + ambient(N) * ao * cav);',
        '  o = vec4(tonemap(applyFog(col, P)), 1.0);',
        '}'
    ].join('\n');
    var TERRAIN_SH_VS = 'layout(location=0) in vec3 aP; uniform mat4 uVP; void main(){ gl_Position = uVP * vec4(aP, 1.0); }';

    // ---- Trees, bushes (instanced) -----------------------------------------------------------------------------
    var TREE_VS = [
        'layout(location=0) in vec3 aP; layout(location=1) in vec3 aN; layout(location=2) in float aPart;',
        'layout(location=3) in vec4 aI0; layout(location=4) in vec4 aI1;',
        'uniform mat4 uVP; out vec3 vP; out vec3 vN; out float vY; out float vPart; out vec3 vTint;',
        'void main(){',
        '  float s = aI0.w, rot = aI1.y, trunkH = aI1.z * s, crownW = aI1.w;',
        '  vec3 p = aP; vec3 n = aN;',
        '  float c = cos(rot), sn = sin(rot);',
        '  if (aPart < 0.5) {',
        '    float wob = sin(p.x * 3.1 + aI1.x * 40.0) * sin(p.y * 2.7 + aI0.x) * sin(p.z * 3.3 + aI0.z);',
        '    p += n * wob * 0.22;',
        '    p = vec3(p.x * crownW, p.y, p.z * crownW) * s; p.y += trunkH + s * 0.7;',
        '    vY = clamp(aP.y * 0.5 + 0.5, 0.0, 1.0);',
        '  } else { p = vec3(p.x * 0.25 * s, p.y * (trunkH + s * 0.4), p.z * 0.25 * s); vY = 0.0; }',
        '  p = vec3(c * p.x + sn * p.z, p.y, -sn * p.x + c * p.z); n = vec3(c * n.x + sn * n.z, n.y, -sn * n.x + c * n.z);',
        '  float sway = sin(uTime * 0.9 + aI0.x * 0.1 + aI0.z * 0.13) * 0.06 * max(p.y - trunkH, 0.0) / max(s, 1.0);',
        '  vP = aI0.xyz + p + vec3(sway, 0.0, sway * 0.6); vN = n; vPart = aPart; vTint = vec3(aI1.x);',
        '  gl_Position = uVP * vec4(vP, 1.0); }'
    ].join('\n');
    var TREE_FS = LIGHTING + '\n' + [
        'in vec3 vP; in vec3 vN; in float vY; in float vPart; in vec3 vTint; out vec4 o;',
        'float lf0(){ return noise3(vP * 0.9); }',
        'void main(){',
        '  vec3 N = normalize(vN);',
        '  float t = vTint.x;',
        '  vec3 alb;',
        '  if (vPart > 0.5) { alb = vec3(0.22, 0.18, 0.14); }',
        '  else {',
        '    float lf = noise3(vP * 0.9); float lf2 = noise3(vP * 2.4);',
        '    alb = mix(vec3(0.07, 0.16, 0.03), vec3(0.22, 0.36, 0.08), t);',
        '    alb = mix(alb, vec3(0.20, 0.33, 0.10), smoothstep(0.75, 1.0, fract(t * 7.3)) * 0.7);',
        '    alb *= 0.55 + 0.6 * lf * (0.75 + 0.45 * lf2);',
        '    N = bumpN(N, vP, lf * 1.2 + lf2 * 0.4, 1.0 * clamp(1.0 - length(vP - uCam) / 250.0, 0.0, 1.0));',
        '  }',
        '  alb = srgb(alb);',
        '  float sh = shadowAt(vP, normalize(vN));',
        '  float ndl = max(dot(N, uSunDir) * 0.8 + 0.2, 0.0);',
        '  float occ = vPart > 0.5 ? 0.35 : mix(0.25, 0.9, vY) * (0.6 + 0.4 * lf0());',
        '  vec3 col = alb * (sunCol() * ndl * sh + ambient(N) * occ);',
        '  o = vec4(tonemap(applyFog(col, vP)), 1.0); }'
    ].join('\n');

    // ---- Boulders (instanced) -----------------------------------------------------------------------------------
    var ROCK_VS = [
        'layout(location=0) in vec3 aP; layout(location=1) in vec3 aN;',
        'layout(location=3) in vec4 aI0; layout(location=4) in vec4 aI1;',
        'uniform mat4 uVP; out vec3 vP; out vec3 vN; out float vSeed;',
        'float rh(vec3 p){ return fract(sin(dot(p, vec3(12.9898, 78.233, 37.719))) * 43758.5453); }',
        'void main(){',
        '  vec3 p = aP; float sd = aI1.x * 31.0;',
        '  float k = 0.0; for (int i = 0; i < 5; i++){ vec3 a = normalize(vec3(rh(vec3(sd, i, 1)), rh(vec3(sd, i, 2)), rh(vec3(sd, i, 3))) - 0.5);',
        '    k += max(dot(p, a) - 0.55, 0.0); }',
        '  p *= 1.0 - k * 0.55;',
        '  p += aN * 0.07 * sin(p.x * 7.0 + sd) * sin(p.y * 6.0 + sd) * sin(p.z * 5.0);',
        '  p *= vec3(1.0, aI1.z, aI1.w) * aI0.w;',
        '  float c = cos(aI1.y), s = sin(aI1.y);',
        '  p = vec3(c * p.x + s * p.z, p.y, -s * p.x + c * p.z);',
        '  vP = aI0.xyz + p; vN = vec3(c * aN.x + s * aN.z, aN.y / aI1.z, -s * aN.x + c * aN.z); vSeed = aI1.x;',
        '  gl_Position = uVP * vec4(vP, 1.0); }'
    ].join('\n');
    var ROCK_FS = LIGHTING + '\n' + [
        'in vec3 vP; in vec3 vN; in float vSeed; out vec4 o;',
        'void main(){',
        '  vec3 Nf = normalize(cross(dFdx(vP), dFdy(vP))); if (dot(Nf, uCam - vP) < 0.0) Nf = -Nf;',
        '  vec3 N = normalize(mix(normalize(vN), Nf, 0.75));',
        '  float f = noise3(vP * 2.6), g = fbm3(vP * 0.7);',
        '  vec3 alb = mix(vec3(0.42, 0.42, 0.40), vec3(0.60, 0.58, 0.55), g);',
        '  alb = mix(alb, vec3(0.66, 0.53, 0.37), smoothstep(0.55, 0.85, noise3(vP * 0.5 + vSeed * 9.0)) * 0.55);',
        '  alb = mix(alb, vec3(0.36, 0.38, 0.33), smoothstep(0.7, 0.95, noise3(vP * 1.3)) * 0.4);',
        '  alb *= 0.8 + 0.3 * f;',
        '  N = bumpN(N, vP, f * 0.5 + g * 0.5, 0.9);',
        '  alb = srgb(alb);',
        '  float sh = shadowAt(vP, Nf);',
        '  float occ = 0.55 + 0.45 * clamp(N.y * 0.5 + 0.5, 0.0, 1.0);',
        '  vec3 col = alb * (sunCol() * max(dot(N, uSunDir), 0.0) * sh + ambient(N) * occ);',
        '  o = vec4(tonemap(applyFog(col, vP)), 1.0); }'
    ].join('\n');

    // ---- Machines and plant -------------------------------------------------------------------------------------
    var OBJ_VS = [
        'layout(location=0) in vec3 aP; layout(location=1) in vec3 aN; layout(location=2) in vec3 aC; layout(location=3) in vec2 aMat;',
        'uniform mat4 uVP; uniform mat4 uModel; out vec3 vP; out vec3 vN; out vec3 vC; out vec2 vMat; out vec3 vL;',
        'void main(){ vec4 w = uModel * vec4(aP, 1.0); vP = w.xyz; vL = aP; vN = normalize(transpose(inverse(mat3(uModel))) * aN); vC = aC; vMat = aMat;',
        '  gl_Position = uVP * w; }'
    ].join('\n');
    var OBJ_FS = LIGHTING + '\n' + [
        'in vec3 vP; in vec3 vN; in vec3 vC; in vec2 vMat; in vec3 vL; out vec4 o;',
        'void main(){',
        '  vec3 N = normalize(vN); vec3 alb = vC; float spec = 0.25, rough = 32.0; float m = vMat.x;',
        '  float grime = noise3(vP * 1.7) * 0.5 + noise3(vP * 6.0) * 0.5;',
        '  if (m < 0.5) { alb *= 0.82 + 0.2 * grime; alb = mix(alb, vec3(0.55, 0.50, 0.44), smoothstep(0.3, 0.0, vL.y) * 0.5); }',
        '  else if (m < 1.5) { spec = 0.05; rough = 8.0; alb *= 0.8 + 0.4 * grime; }',
        '  else if (m < 2.5) { spec = 1.2; rough = 90.0; }',
        '  else if (m < 3.5) { float g = noise3(vP * 6.0); alb = mix(vec3(0.42), vec3(0.62, 0.61, 0.58), g); N = bumpN(N, vP, g * 0.3, 1.0); spec = 0.0; }',
        '  else { float u = vMat.y - uTime * 1.8; float lump = step(0.45, noise3(vec3(u * 3.0, vL.z * 4.0, 0.0)));',
        '    alb = mix(vec3(0.07), vec3(0.52, 0.51, 0.49) * (0.8 + 0.4 * noise3(vec3(u * 9.0, vL.z * 9.0, 1.0))), lump); spec = 0.0; }',
        '  alb = srgb(alb);',
        '  float sh = shadowAt(vP, N);',
        '  vec3 V = normalize(uCam - vP); vec3 Hh = normalize(V + uSunDir);',
        '  float ndl = max(dot(N, uSunDir), 0.0);',
        '  vec3 col = alb * (sunCol() * ndl * sh + ambient(N) * 0.85) + sunCol() * spec * pow(max(dot(N, Hh), 0.0), rough) * sh * ndl * 0.25;',
        '  if (m > 1.5 && m < 2.5) col += skyColor(reflect(-V, N)) * 0.12;',
        '  o = vec4(tonemap(applyFog(col, vP)), 1.0); }'
    ].join('\n');
    var OBJ_SH_VS = 'layout(location=0) in vec3 aP; uniform mat4 uVP; uniform mat4 uModel; void main(){ gl_Position = uVP * uModel * vec4(aP, 1.0); }';

    // ---- Sky ----------------------------------------------------------------------------------------------------
    var SKY_VS = 'out vec2 vUv; void main(){ vec2 p = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2); vUv = p * 2.0 - 1.0; gl_Position = vec4(vUv, 1.0, 1.0); }';
    var SKY_FS = [
        'uniform mat4 uInvVP; in vec2 vUv; out vec4 o;',
        'float n2(vec2 p){ return noise3(vec3(p, 0.5)); }',
        'void main(){',
        '  vec4 a = uInvVP * vec4(vUv, -1.0, 1.0), b = uInvVP * vec4(vUv, 1.0, 1.0);',
        '  vec3 d = normalize(b.xyz / b.w - a.xyz / a.w);',
        '  vec3 c = skyColor(d);',
        '  if (d.y > 0.0) {',
        '    vec2 uv = d.xz / (d.y + 0.06) * 0.9 + vec2(uTime * 0.008, uTime * 0.003);',
        '    float n = 0.0, amp = 0.55; vec2 q = uv;',
        '    for (int i = 0; i < 5; i++){ n += amp * n2(q); q = q * 2.1 + vec2(5.2, 1.3); amp *= 0.5; }',
        '    float cov = smoothstep(0.50, 0.78, n) ;',
        '    float lit = smoothstep(0.45, 0.9, n2(uv * 2.0 + 3.0) * 0.5 + n * 0.6);',
        '    vec3 cc = mix(vec3(0.70, 0.74, 0.80), vec3(1.25, 1.24, 1.20), lit) * 1.3;',
        '    c = mix(c, cc, cov * smoothstep(0.0, 0.18, d.y) * 0.95);',
        '  }',
        '  c = mix(c, hazeColor(d), smoothstep(0.12, 0.0, d.y) * 0.6);',
        '  o = vec4(tonemap(c), 1.0); }'
    ].join('\n');

    // ---- Dust and falling stone ---------------------------------------------------------------------------------
    var PART_VS = [
        'layout(location=0) in vec4 aP; layout(location=1) in vec4 aC;',
        'uniform mat4 uVP; uniform float uScale; out vec4 vC; out vec3 vW;',
        'void main(){ vec4 q = uVP * vec4(aP.xyz, 1.0); gl_Position = q; gl_PointSize = clamp(aP.w * uScale / q.w, 1.0, 256.0); vC = aC; vW = aP.xyz; }'
    ].join('\n');
    var PART_FS = LIGHTING + '\n' + [
        'in vec4 vC; in vec3 vW; out vec4 o;',
        'void main(){ vec2 d = gl_PointCoord * 2.0 - 1.0; float r = dot(d, d); if (r > 1.0) discard;',
        '  float a = vC.a * (vC.a > 0.9 ? 1.0 : (1.0 - r) * (1.0 - r));',
        '  vec3 col = srgb(vC.rgb) * (sunCol() * 0.55 + ambient(vec3(0, 1, 0)));',
        '  o = vec4(tonemap(applyFog(col, vW)), a); }'
    ].join('\n');

    var progs = {};
    function* compileAll() {
        var list = [['terrain', TERRAIN_VS, TERRAIN_FS], ['terrainSh', TERRAIN_SH_VS, SHADOW_FS], ['tree', TREE_VS, TREE_FS], ['treeSh', TREE_VS, SHADOW_FS],
            ['rock', ROCK_VS, ROCK_FS], ['rockSh', ROCK_VS, SHADOW_FS], ['obj', OBJ_VS, OBJ_FS], ['objSh', OBJ_SH_VS, SHADOW_FS],
            ['sky', SKY_VS, SKY_FS], ['part', PART_VS, PART_FS]];
        for (var i = 0; i < list.length; i++) { progs[list[i][0]] = program(list[i][1], list[i][2]); yield; }
    }

    function vbo(data, target) {
        var b = gl.createBuffer();
        gl.bindBuffer(target || gl.ARRAY_BUFFER, b);
        gl.bufferData(target || gl.ARRAY_BUFFER, data, gl.STATIC_DRAW);
        return b;
    }
    function attribs(layout, stride, divisor) {
        var off = 0;
        for (var i = 0; i < layout.length; i++) {
            var loc = layout[i][0], size = layout[i][1];
            gl.enableVertexAttribArray(loc);
            gl.vertexAttribPointer(loc, size, gl.FLOAT, false, stride * 4, off * 4);
            if (divisor) gl.vertexAttribDivisor(loc, 1);
            off += size;
        }
    }

    // ------------------------------------------------------------------------------------------------------------
    // Build the terrain mesh: a grid that is about 1 m apart in the pit and grows to 30 m on the far hills.
    // ------------------------------------------------------------------------------------------------------------
    function axis(min, max, f0, f1, step, maxStep) {
        var xs = [], x, s;
        for (x = f0; x <= f1; x += step) xs.push(x);
        s = step; x = xs[xs.length - 1];
        while (x < max) { s = Math.min(s * 1.045, maxStep); x += s; xs.push(x); }
        var left = []; s = step; x = f0;
        while (x > min) { s = Math.min(s * 1.045, maxStep); x -= s; left.push(x); }
        return left.reverse().concat(xs);
    }

    function* buildTerrain() {
        var xs = axis(-2200, 2400, -235, 225, 1.0, 30);
        var zs = axis(-360, 2600, -175, 135, 1.0, 30);
        var nx = xs.length, nz = zs.length, n = nx * nz;
        var hgt = new Float32Array(n), M = new Float32Array(n * 8), LAT = new Float32Array(n).fill(99), KN = new Float32Array(n);
        var routePts = route1.pts.concat(route2.pts, route3.pts);
        var i, j, k;
        for (j = 0; j < nz; j++) for (i = 0; i < nx; i++) {
            if (i === 0 && (j & 3) === 0) yield;
            k = j * nx + i;
            var x = xs[i], z = zs[j], s = sample(x, z);
            hgt[k] = s.h; KN[k] = s.knoll;
            var road = 0;
            if (s.ledge === 2 && x > -60 && x < 90 && z > -40 && z < 50) {
                var best = 1e9, bi = 0;
                for (var r = 0; r < routePts.length - 1; r++) {
                    var dx = routePts[r][0] - x, dz = routePts[r][1] - z, dd = dx * dx + dz * dz;
                    if (dd < best) { best = dd; bi = r; }
                }
                road = smoothstep(9, 3, Math.sqrt(best));
                // signed distance across the road, for the wheel ruts
                var ra = routePts[bi], rb = routePts[bi + 1], tx = rb[0] - ra[0], tz = rb[1] - ra[1], tl = Math.hypot(tx, tz) || 1;
                LAT[k] = ((x - ra[0]) * tz - (z - ra[1]) * tx) / tl;
            }
            M[k * 8] = s.forest; M[k * 8 + 1] = s.pile; M[k * 8 + 2] = s.rubble;
            M[k * 8 + 4] = road; M[k * 8 + 5] = s.ledge; M[k * 8 + 6] = s.inside ? 0 : (1 - s.forest) * smoothstep(0, 6, s.out); M[k * 8 + 7] = s.carpet;
        }
        // horizon-based ambient occlusion from the height grid
        var dirs = [[1, 0], [-1, 0], [0, 1], [0, -1], [1, 1], [-1, -1], [1, -1], [-1, 1]], steps = [2, 5, 10, 18, 30];
        for (j = 0; j < nz; j++) for (i = 0; i < nx; i++) {
            if (i === 0 && (j & 7) === 0) yield;
            k = j * nx + i;
            var occ = 0;
            for (var d = 0; d < 8; d++) {
                var maxs = 0;
                for (var st = 0; st < steps.length; st++) {
                    var ii = i + dirs[d][0] * steps[st], jj = j + dirs[d][1] * steps[st];
                    if (ii < 0 || jj < 0 || ii >= nx || jj >= nz) break;
                    var dh = hgt[jj * nx + ii] - hgt[k], dl = Math.hypot(xs[ii] - xs[i], zs[jj] - zs[j]);
                    var sl = dh / Math.hypot(dh, dl);
                    if (sl > maxs) maxs = sl;
                }
                occ += maxs;
            }
            M[k * 8 + 3] = clamp(1 - occ / 8 * 1.1, 0.25, 1);
        }
        var V = new Float32Array(n * 16);
        for (j = 0; j < nz; j++) for (i = 0; i < nx; i++) {
            k = j * nx + i;
            var i0 = Math.max(i - 1, 0), i1 = Math.min(i + 1, nx - 1), j0 = Math.max(j - 1, 0), j1 = Math.min(j + 1, nz - 1);
            var gx = (hgt[j * nx + i1] - hgt[j * nx + i0]) / (xs[i1] - xs[i0]);
            var gz = (hgt[j1 * nx + i] - hgt[j0 * nx + i]) / (zs[j1] - zs[j0]);
            var nl = Math.hypot(gx, 1, gz), o = k * 16;
            V[o] = xs[i]; V[o + 1] = hgt[k]; V[o + 2] = zs[j];
            V[o + 3] = -gx / nl; V[o + 4] = 1 / nl; V[o + 5] = -gz / nl;
            for (var q = 0; q < 8; q++) V[o + 6 + q] = M[k * 8 + q];
            V[o + 14] = LAT[k]; V[o + 15] = KN[k];
        }
        var I = new Uint32Array((nx - 1) * (nz - 1) * 6), c = 0;
        for (j = 0; j < nz - 1; j++) for (i = 0; i < nx - 1; i++) {
            var a = j * nx + i, b = a + 1, e = a + nx, f = e + 1;
            // split each quad along the shorter diagonal so faces stay crisp
            if (Math.abs(hgt[a] - hgt[f]) < Math.abs(hgt[b] - hgt[e])) { I[c++] = a; I[c++] = e; I[c++] = f; I[c++] = a; I[c++] = f; I[c++] = b; }
            else { I[c++] = a; I[c++] = e; I[c++] = b; I[c++] = b; I[c++] = e; I[c++] = f; }
        }
        var vao = gl.createVertexArray();
        gl.bindVertexArray(vao);
        vbo(V);
        attribs([[0, 3], [1, 3], [2, 4], [3, 4], [4, 2]], 16);
        vbo(I, gl.ELEMENT_ARRAY_BUFFER);
        gl.bindVertexArray(null);
        return { vao: vao, count: I.length };
    }

    // ------------------------------------------------------------------------------------------------------------
    // Geometry helpers
    // ------------------------------------------------------------------------------------------------------------
    function icosphere(sub) {
        var t = (1 + Math.sqrt(5)) / 2;
        var v = [[-1, t, 0], [1, t, 0], [-1, -t, 0], [1, -t, 0], [0, -1, t], [0, 1, t], [0, -1, -t], [0, 1, -t], [t, 0, -1], [t, 0, 1], [-t, 0, -1], [-t, 0, 1]].map(norm3);
        var f = [[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8], [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9], [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1]];
        for (var s = 0; s < sub; s++) {
            var cache = {}, nf = [];
            var mid = function (a, b) {
                var key = a < b ? a + '_' + b : b + '_' + a;
                if (cache[key] === undefined) { var p = norm3([(v[a][0] + v[b][0]) / 2, (v[a][1] + v[b][1]) / 2, (v[a][2] + v[b][2]) / 2]); cache[key] = v.length; v.push(p); }
                return cache[key];
            };
            for (var i = 0; i < f.length; i++) {
                var a = f[i][0], b = f[i][1], c = f[i][2], ab = mid(a, b), bc = mid(b, c), ca = mid(c, a);
                nf.push([a, ab, ca], [b, bc, ab], [c, ca, bc], [ab, bc, ca]);
            }
            f = nf;
        }
        return { v: v, f: f };
    }

    // Mesh builder for boxes and cylinders with per-vertex color and material: [pos3, nrm3, col3, mat2]
    function Mesh() { this.d = []; }
    Mesh.prototype.tri = function (m, a, b, c, n, col, mat, u) {
        var nn = norm3(n);
        [a, b, c].forEach(function (p, idx) {
            var w = xform(m, p[0], p[1], p[2]);
            this.d.push(w[0], w[1], w[2], nn[0], nn[1], nn[2], col[0], col[1], col[2], mat, u ? u[idx] : 0);
        }, this);
    };
    // box centred at (cx,cy,cz) in the frame m (rigid), size (sx,sy,sz)
    Mesh.prototype.box = function (m, cx, cy, cz, sx, sy, sz, col, mat, beltLen) {
        var x0 = cx - sx / 2, x1 = cx + sx / 2, y0 = cy - sy / 2, y1 = cy + sy / 2, z0 = cz - sz / 2, z1 = cz + sz / 2;
        var self = this;
        function quad(p0, p1, p2, p3, n, u) {
            var nw = norm3(sub3(xform(m, n[0], n[1], n[2]), xform(m, 0, 0, 0)));
            var mm = (beltLen && n[1] > 0) ? 4 : (mat || 0);
            self.tri(m, p0, p1, p2, nw, col, mm, u ? [u[0], u[1], u[2]] : null);
            self.tri(m, p0, p2, p3, nw, col, mm, u ? [u[0], u[2], u[3]] : null);
        }
        var ub = beltLen ? [0, 0, beltLen, beltLen] : null;
        quad([x0, y1, z0], [x0, y1, z1], [x1, y1, z1], [x1, y1, z0], [0, 1, 0], ub);
        quad([x0, y0, z0], [x1, y0, z0], [x1, y0, z1], [x0, y0, z1], [0, -1, 0]);
        quad([x1, y0, z0], [x1, y1, z0], [x1, y1, z1], [x1, y0, z1], [1, 0, 0]);
        quad([x0, y0, z1], [x0, y1, z1], [x0, y1, z0], [x0, y0, z0], [-1, 0, 0]);
        quad([x0, y0, z1], [x1, y0, z1], [x1, y1, z1], [x0, y1, z1], [0, 0, 1]);
        quad([x1, y0, z0], [x0, y0, z0], [x0, y1, z0], [x1, y1, z0], [0, 0, -1]);
        return this;
    };
    // cylinder along local z, centred at (cx,cy,cz)
    Mesh.prototype.cyl = function (m, cx, cy, cz, r, len, seg, col, mat) {
        var z0 = cz - len / 2, z1 = cz + len / 2, o = xform(m, 0, 0, 0);
        for (var i = 0; i < seg; i++) {
            var a0 = i / seg * 2 * PI, a1 = (i + 1) / seg * 2 * PI;
            var p0 = [cx + Math.cos(a0) * r, cy + Math.sin(a0) * r], p1 = [cx + Math.cos(a1) * r, cy + Math.sin(a1) * r];
            var am = (a0 + a1) / 2, nw = norm3(sub3(xform(m, Math.cos(am), Math.sin(am), 0), o));
            this.tri(m, [p0[0], p0[1], z0], [p1[0], p1[1], z0], [p1[0], p1[1], z1], nw, col, mat);
            this.tri(m, [p0[0], p0[1], z0], [p1[0], p1[1], z1], [p0[0], p0[1], z1], nw, col, mat);
            var nz1 = norm3(sub3(xform(m, 0, 0, 1), o)), nz0 = [-nz1[0], -nz1[1], -nz1[2]];
            var hub = mat === 1 && i % 2 ? col : col;
            this.tri(m, [cx, cy, z1], [p0[0], p0[1], z1], [p1[0], p1[1], z1], nz1, hub, mat);
            this.tri(m, [cx, cy, z0], [p1[0], p1[1], z0], [p0[0], p0[1], z0], nz0, hub, mat);
        }
        return this;
    };
    Mesh.prototype.ellipsoid = function (m, cx, cy, cz, rx, ry, rz, col, mat, half) {
        var ico = icosphere(2), self = this;
        ico.f.forEach(function (f) {
            var p = f.map(function (i) { var v = ico.v[i]; return [cx + v[0] * rx, cy + (half ? Math.max(v[1], -0.05) : v[1]) * ry, cz + v[2] * rz]; });
            var c = ico.v[f[0]], n = norm3(sub3(xform(m, c[0] / rx, c[1] / ry, c[2] / rz), xform(m, 0, 0, 0)));
            self.tri(m, p[0], p[1], p[2], n, col, mat);
        });
        return this;
    };
    Mesh.prototype.beam = function (m, a, b, w, h, col, mat, belt) {
        // a box from point a to point b (in frame m), w wide (z) and h tall
        var dx = b[0] - a[0], dy = b[1] - a[1], dz = b[2] - a[2], L = Math.hypot(dx, dy, dz);
        var yaw = Math.atan2(-dz, dx), pitch = Math.atan2(dy, Math.hypot(dx, dz));
        var f = chain(m, T(a[0], a[1], a[2]), RY(yaw), RZ(pitch));
        return this.box(f, L / 2, 0, 0, L, h, w, col, mat, belt ? L : 0);
    };
    Mesh.prototype.upload = function () {
        var vao = gl.createVertexArray();
        gl.bindVertexArray(vao);
        vbo(new Float32Array(this.d));
        attribs([[0, 3], [1, 3], [2, 3], [3, 2]], 11);
        gl.bindVertexArray(null);
        return { vao: vao, count: this.d.length / 11 };
    };
    function sub3(a, b) { return [a[0] - b[0], a[1] - b[1], a[2] - b[2]]; }

    var YEL = [0.86, 0.66, 0.16], YEL_D = [0.70, 0.52, 0.12], DARK = [0.13, 0.13, 0.13], STEEL = [0.36, 0.37, 0.38], GLASS = [0.10, 0.13, 0.16];
    var RUBBER = [0.06, 0.06, 0.06], WHITE = [0.82, 0.83, 0.82], RUST = [0.45, 0.30, 0.18], I4 = m4();

    // ---- Excavator (hierarchy: undercarriage, house, boom, stick, bucket) ---------------------------------------
    var EX_L1 = 6.6, EX_L2 = 3.6;
    function buildExcavator() {
        var base = new Mesh(), house = new Mesh(), boom = new Mesh(), stick = new Mesh(), bucket = new Mesh(), bload = new Mesh();
        base.box(I4, 0, 0.55, 1.75, 5.8, 1.1, 0.9, DARK, 1).box(I4, 0, 0.55, -1.75, 5.8, 1.1, 0.9, DARK, 1)
            .box(I4, 0, 1.15, 0, 3.4, 0.7, 2.6, [0.2, 0.2, 0.2], 0).box(I4, 0, 1.45, 0, 1.8, 0.4, 1.8, DARK, 0);
        for (var i = -2; i <= 2; i++) { base.cyl(I4, i * 1.25, 0.45, 1.75, 0.35, 1.0, 8, [0.18, 0.18, 0.18], 1); base.cyl(I4, i * 1.25, 0.45, -1.75, 0.35, 1.0, 8, [0.18, 0.18, 0.18], 1); }
        house.box(I4, -0.7, 2.45, 0, 4.4, 1.7, 3.1, YEL, 0)
            .box(I4, -3.1, 2.35, 0, 1.0, 1.55, 3.2, YEL_D, 0)
            .box(I4, -1.3, 3.35, -0.4, 2.4, 0.25, 2.0, YEL_D, 0)
            .box(I4, 0.75, 3.95, 1.05, 1.5, 1.5, 1.05, YEL, 0)
            .box(I4, 0.8, 4.05, 1.05, 1.52, 0.9, 0.95, GLASS, 2)
            .box(I4, 0.78, 4.05, 1.06, 1.3, 0.9, 1.07, GLASS, 2)
            .box(I4, -1.9, 3.5, -1.1, 0.25, 0.9, 0.25, DARK, 0);
        boom.box(I4, EX_L1 * 0.5, 0, 0, EX_L1 + 0.6, 0.85, 0.75, YEL, 0)
            .box(I4, EX_L1 * 0.32, 0.65, 0, 2.6, 0.35, 0.3, YEL_D, 0)
            .cyl(I4, EX_L1 * 0.3, -0.55, 0, 0.18, 0.9, 8, STEEL, 2);
        stick.box(I4, EX_L2 * 0.5, 0, 0, EX_L2 + 0.4, 0.6, 0.55, YEL, 0).cyl(I4, 0.3, 0.45, 0, 0.14, 0.7, 8, STEEL, 2);
        bucket.box(I4, 0.55, -0.55, 0, 0.25, 1.3, 1.55, DARK, 0)
            .box(I4, 0.15, -1.15, 0, 1.0, 0.18, 1.55, DARK, 0)
            .box(I4, 0.15, -0.55, 0.74, 1.0, 1.2, 0.1, [0.25, 0.22, 0.18], 0).box(I4, 0.15, -0.55, -0.74, 1.0, 1.2, 0.1, [0.25, 0.22, 0.18], 0);
        for (var t = -2; t <= 2; t++) bucket.box(I4, -0.42, -1.2, t * 0.33, 0.3, 0.12, 0.12, STEEL, 2);
        bload.ellipsoid(I4, 0.15, -0.7, 0, 0.6, 0.55, 0.7, [0.55, 0.55, 0.53], 3, false);
        return { base: base.upload(), house: house.upload(), boom: boom.upload(), stick: stick.upload(), bucket: bucket.upload(), load: bload.upload() };
    }

    // ---- Rigid haul truck --------------------------------------------------------------------------------------
    var WHEEL_R = 1.25;
    function buildTruck() {
        var body = new Mesh(), wheel = new Mesh(), bed = new Mesh(), load = new Mesh();
        body.box(I4, -0.4, 1.55, 0, 7.6, 0.8, 1.8, DARK, 0)
            .box(I4, 3.3, 2.25, 0, 1.6, 1.6, 2.7, YEL, 0)
            .box(I4, 4.12, 2.1, 0, 0.1, 1.2, 2.2, DARK, 0)
            .box(I4, 3.8, 3.15, 0, 1.1, 0.12, 4.6, YEL_D, 0)
            .box(I4, 2.75, 3.95, -1.35, 1.45, 1.5, 1.3, YEL, 0)
            .box(I4, 2.8, 4.1, -1.35, 1.47, 0.85, 1.2, GLASS, 2)
            .box(I4, 2.78, 4.1, -1.36, 1.25, 0.85, 1.32, GLASS, 2)
            .box(I4, 3.9, 2.4, 2.25, 0.6, 1.0, 0.25, DARK, 0)
            .box(I4, 4.2, 3.35, -2.0, 0.15, 0.15, 0.15, [1, 0.9, 0.6], 2);
        wheel.cyl(I4, 0, 0, 0, WHEEL_R, 0.95, 18, RUBBER, 1).cyl(I4, 0, 0, 0, 0.62, 1.0, 10, [0.55, 0.45, 0.2], 0);
        bed.box(I4, 3.5, 0.25, 0, 7.2, 0.35, 4.3, YEL, 0)
            .box(I4, 3.5, 1.15, 2.1, 7.2, 1.8, 0.2, YEL, 0).box(I4, 3.5, 1.15, -2.1, 7.2, 1.8, 0.2, YEL, 0)
            .box(I4, 7.05, 1.4, 0, 0.3, 2.3, 4.3, YEL, 0)
            .box(I4, 7.9, 2.45, 0, 1.9, 0.18, 4.3, YEL_D, 0)
            .box(I4, 3.5, 2.0, 2.15, 7.2, 0.15, 0.32, YEL_D, 0).box(I4, 3.5, 2.0, -2.15, 7.2, 0.15, 0.32, YEL_D, 0);
        for (var r = 0; r < 4; r++) bed.box(I4, 1.0 + r * 1.8, 1.1, 2.24, 0.18, 1.5, 0.12, YEL_D, 0).box(I4, 1.0 + r * 1.8, 1.1, -2.24, 0.18, 1.5, 0.12, YEL_D, 0);
        load.ellipsoid(I4, 3.6, 0.35, 0, 3.4, 1.0, 1.95, [0.56, 0.56, 0.54], 3, true);
        return { body: body.upload(), wheel: wheel.upload(), bed: bed.upload(), load: load.upload() };
    }

    // ---- Crushing and screening plant, hopper, conveyors, site office --------------------------------------------
    var CONVEYORS = [];
    function buildPlant() {
        var m = new Mesh();
        var g = function (x, z) { return groundAt(x, z); };
        // feed hopper the trucks reverse into
        var hx = 68.5, hz = 10, hy = g(hx, hz);
        m.box(I4, hx + 1.2, hy + 1.2, hz, 4.5, 2.4, 7.5, [0.55, 0.54, 0.50], 3);
        m.box(I4, hx + 2.5, hy + 3.6, hz, 4.0, 2.4, 6.5, RUST, 0);
        m.box(I4, hx + 0.6, hy + 4.1, hz + 3.3, 2.8, 1.4, 0.15, RUST, 0).box(I4, hx + 0.6, hy + 4.1, hz - 3.3, 2.8, 1.4, 0.15, RUST, 0);
        m.box(I4, hx + 0.5, hy + 2.5, hz, 0.6, 0.6, 7.0, [0.6, 0.58, 0.52], 3);
        // primary crusher and tower
        var tx = 84, tz = 25, ty = g(tx, tz);
        for (var lx = -1; lx <= 1; lx += 2) for (var lz = -1; lz <= 1; lz += 2) m.box(I4, tx + lx * 3, ty + 5, tz + lz * 3, 0.35, 10, 0.35, STEEL, 2);
        m.box(I4, tx, ty + 4, tz, 6.6, 0.3, 6.6, STEEL, 0).box(I4, tx, ty + 9.8, tz, 7.2, 0.3, 7.2, STEEL, 0);
        m.box(I4, tx, ty + 12.3, tz, 7.6, 4.6, 6.4, WHITE, 0).box(I4, tx, ty + 14.75, tz, 8.0, 0.3, 6.8, [0.62, 0.63, 0.64], 0);
        m.box(I4, tx - 3.81, ty + 12.6, tz - 1.2, 0.05, 1.0, 2.2, GLASS, 2);
        m.box(I4, tx + 1.0, ty + 6.5, tz, 3.0, 3.6, 3.5, [0.48, 0.42, 0.30], 0);
        m.box(I4, tx, ty + 2.0, tz, 4.0, 4.0, 4.0, [0.34, 0.33, 0.30], 0);
        for (var rr = 0; rr < 3; rr++) m.box(I4, tx - 3.4, ty + 4.5 + rr * 2.7, tz + 3.2, 0.08, 0.08, 6.4, YEL, 2);
        m.box(I4, tx + 4.5, ty + 7.5, tz - 2, 1.5, 0.15, 1.5, STEEL, 0);
        function conveyor(a, b, legs) {
            var belt = new Mesh();
            m.beam(I4, [a[0], a[1] - 0.55, a[2]], [b[0], b[1] - 0.55, b[2]], 1.9, 0.9, [0.32, 0.30, 0.27], 0);
            m.beam(I4, [a[0], a[1] - 1.05, a[2]], [b[0], b[1] - 1.05, b[2]], 1.6, 0.12, STEEL, 2);
            m.beam(I4, [a[0], a[1] + 0.25, a[2]], [b[0], b[1] + 0.25, b[2]], 0.12, 0.45, YEL_D, 0);
            belt.beam(I4, [a[0], a[1], a[2]], [b[0], b[1], b[2]], 1.1, 0.12, DARK, 0, true);
            var L = Math.hypot(b[0] - a[0], b[2] - a[2]);
            for (var i = 1; i <= legs; i++) {
                var t = i / (legs + 1), x = lerp(a[0], b[0], t), y = lerp(a[1], b[1], t), z = lerp(a[2], b[2], t), gy = g(x, z);
                m.beam(I4, [x, gy, z + 1.0], [x, y - 1, z + 0.8], 0.25, 0.25, STEEL, 2);
                m.beam(I4, [x, gy, z - 1.0], [x, y - 1, z - 0.8], 0.25, 0.25, STEEL, 2);
                m.box(I4, x, gy + 0.2, z, 0.6, 0.4, 2.6, [0.6, 0.6, 0.58], 3);
                m.beam(I4, [x, gy + 0.5, z + 1.0], [x, y - 1.1, z - 0.9], 0.12, 0.12, STEEL, 2);
            }
            m.box(I4, b[0], b[1], b[2], 1.3, 1.3, 1.6, [0.35, 0.33, 0.3], 0);
            CONVEYORS.push({ belt: belt.upload(), a: a, b: b, len: L });
        }
        // hopper to tower, tower to the main stockpile, tower to the radial stockpile
        conveyor([hx + 3.5, hy + 2.0, hz], [tx - 3.3, ty + 9.6, tz - 1.0], 2);
        var p0 = PILES[0];
        conveyor([tx - 3.4, ty + 6.0, tz + 2.4], [p0[0] + 1.5, g(p0[0], p0[1]) + p0[3] + 3.8, p0[1] - 1.5], 4);
        var p2 = PILES[2];
        conveyor([tx + 1.5, ty + 4.0, tz - 3.6], [p2[0] - 0.5, g(p2[0], p2[1]) + p2[3] + 3.2, p2[1] + 1.0], 2);
        // site office, fuel tank and a service pickup at the east edge of the floor
        var ox = 88, oz = -20, oy = g(ox, oz);
        m.box(I4, ox, oy + 1.5, oz, 3.2, 3.0, 9.0, [0.86, 0.86, 0.82], 0).box(I4, ox, oy + 3.1, oz, 3.6, 0.25, 9.4, [0.55, 0.56, 0.58], 0);
        m.box(I4, ox - 1.61, oy + 1.8, oz + 2, 0.05, 1.0, 1.6, GLASS, 2).box(I4, ox - 1.61, oy + 1.8, oz - 2, 0.05, 1.0, 1.6, GLASS, 2);
        var vx = 79, vz = -9, vy = g(vx, vz), vm = chain(T(vx, vy, vz), RY(0.4));
        m.box(vm, 0, 0.9, 0, 5.4, 0.9, 2.0, [0.62, 0.08, 0.06], 0).box(vm, 0.7, 1.75, 0, 2.0, 0.85, 1.9, [0.62, 0.08, 0.06], 0)
            .box(vm, 0.75, 1.8, 0, 2.02, 0.55, 1.92, GLASS, 2);
        [[-1.7, 1], [-1.7, -1], [1.6, 1], [1.6, -1]].forEach(function (w) { m.cyl(vm, w[0], 0.42, w[1], 0.42, 0.3, 10, RUBBER, 1); });
        m.cyl(chain(T(84, g(84, -30), -30), RY(0.2)), 0, 1.4, 0, 1.3, 5.0, 14, WHITE, 0);
        return m.upload();
    }

    // ------------------------------------------------------------------------------------------------------------
    // Trees, bushes, boulders
    // ------------------------------------------------------------------------------------------------------------
    function buildTreeMesh() {
        var ico = icosphere(1), d = [];
        var blobs = [[0, 0.25, 0, 1.0], [0.42, -0.12, 0.2, 0.72], [-0.38, -0.05, -0.28, 0.75], [0.05, 0.75, -0.1, 0.62]];
        blobs.forEach(function (b) {
            ico.f.forEach(function (f) {
                f.forEach(function (i) { var v = ico.v[i]; d.push(b[0] + v[0] * b[3], b[1] + v[1] * b[3], b[2] + v[2] * b[3], v[0], v[1], v[2], 0); });
            });
        });
        for (var i = 0; i < 6; i++) {
            var a0 = i / 6 * 2 * PI, a1 = (i + 1) / 6 * 2 * PI, c0 = Math.cos(a0), s0 = Math.sin(a0), c1 = Math.cos(a1), s1 = Math.sin(a1);
            d.push(c0, 0, s0, c0, 0, s0, 1, c1, 0, s1, c1, 0, s1, 1, c1, 1, s1, c1, 0, s1, 1);
            d.push(c0, 0, s0, c0, 0, s0, 1, c1, 1, s1, c1, 0, s1, 1, c0, 1, s0, c0, 0, s0, 1);
        }
        return { data: new Float32Array(d), count: d.length / 7 };
    }
    function* buildTrees(mesh) {
        seed = 7;
        var inst = [];
        // individual trees along the rim; beyond them the forest is the canopy surface of the terrain
        for (var x = -420; x < 520; x += 4.6) for (var z = -230; z < 420; z += 4.6) {
            if (z === -230 && (Math.round(x / 4.6) & 7) === 0) yield;
            var px = x + (rand() - 0.5) * 4.2, pz = z + (rand() - 0.5) * 4.2;
            var s = sample(px, pz);
            if (s.forest < 0.6) { if (!(s.forest > 0.05 && rand() < 0.25)) continue; }
            var dFromRim = s.carpet;
            if (dFromRim > 0.9) continue;
            if (Math.hypot(px - CAM[0], pz - CAM[2]) < 50) continue;
            var sc = 3.2 + rand() * 3.0, trunk = 0.5 + rand() * 1.1;
            var yb = s.base;
            if (dFromRim > 0.05) yb = Math.max(yb, s.h - (sc * 2.2 + trunk * sc * 0.7));
            inst.push(px, yb - 0.3, pz, sc, rand(), rand() * 6.28, trunk, 0.85 + rand() * 0.35);
        }
        // shrubs in the foreground and scrub on the upper benches
        for (var b = 0; b < 45; b++) {
            var sx = rand() < 0.7 ? -1.1 + rand() * 0.5 : 0.55 + rand() * 0.55, gq = groundUnderScreen(sx, -1.1 + rand() * 0.3);
            if (!gq) continue;
            var bx = gq[0], bz = gq[1], sb = sample(bx, bz);
            inst.push(bx, sb.base - 0.15, bz, 0.35 + rand() * 0.5, 0.1 + rand() * 0.45, rand() * 6.28, 0, 1.1 + rand() * 0.4);
        }
        var vao = gl.createVertexArray();
        gl.bindVertexArray(vao);
        vbo(mesh.data); attribs([[0, 3], [1, 3], [2, 1]], 7);
        vbo(new Float32Array(inst)); attribs([[3, 4], [4, 4]], 8, true);
        gl.bindVertexArray(null);
        return { vao: vao, count: mesh.count, instances: inst.length / 8 };
    }
    function* buildRocks() {
        var ico = icosphere(2), d = [];
        ico.f.forEach(function (f) { f.forEach(function (i) { var v = ico.v[i]; d.push(v[0], v[1], v[2], v[0], v[1], v[2]); }); });
        seed = 99;
        var inst = [];
        function add(x, z, s, sink) { var y = groundAt(x, z); inst.push(x, y - s * (sink || 0.25), z, s, rand(), rand() * 6.28, 0.55 + rand() * 0.35, 0.7 + rand() * 0.5); }
        // big foreground boulders below the viewpoint
        // big boulders along the bottom of the view: (screen x, screen y, size)
        [[-0.92, -1.05, 3.2], [-0.62, -1.0, 2.4], [-0.35, -1.08, 3.4], [0.0, -1.1, 2.2], [0.3, -1.06, 2.8], [0.58, -1.0, 2.0], [0.9, -1.04, 3.0],
         [-0.78, -0.86, 1.3], [0.45, -0.9, 1.2], [-0.15, -0.95, 1.0], [0.75, -0.86, 1.1], [-0.5, -0.88, 0.9]]
            .forEach(function (r) { var q = groundUnderScreen(r[0], r[1]); if (q) add(q[0], q[1], r[2], 0.3); });
        for (var i = 0; i < 70; i++) { var q = groundUnderScreen(-1.1 + rand() * 2.2, -1.1 + rand() * 0.3); if (q) add(q[0], q[1], 0.2 + rand() * 0.7, 0.3); }
        // blasted rock on the pile and loose blocks along the toes of the faces
        for (var j = 0; j < 320; j++) {
            var a = rand() * 2 * PI, r = Math.sqrt(rand()) * MOUND[2] * 1.1;
            var Mj = MOUNDS[j % 5 < 3 ? 0 : j % 5 === 3 ? 1 : 2];
            r *= Mj[2] / MOUND[2];
            add(Mj[0] + Math.cos(a) * r / Mj[4], Mj[1] + Math.sin(a) * r, 0.35 + rand() * 1.2, 0.35);
        }
        // stray stones on the floor
        for (var f = 0; f < 160; f++) {
            var fx = -90 + rand() * 170, fz = -50 + rand() * 100, sf = sample(fx, fz);
            if (sf.ledge !== 2 || sf.pile > 0.05) continue;
            if (Math.abs(fx - LOAD[0]) < 18 && Math.abs(fz - LOAD[1]) < 9) continue;
            add(fx, fz, 0.25 + rand() * 0.6, 0.4);
        }
        yield;
        for (var k = 0; k < 520; k++) {
            if ((k & 63) === 0) yield;
            var x = -230 + rand() * 460, z = -160 + rand() * 280, s = sample(x, z);
            if (s.rubble < 0.35 || s.pile > 0.1) continue;
            if (Math.abs(x - LOAD[0]) < 20 && Math.abs(z - LOAD[1]) < 10) continue;
            if (Math.hypot(x - CAM[0], z - CAM[2]) < 30) continue;
            add(x, z, 0.3 + rand() * 1.1, 0.35);
        }
        var vao = gl.createVertexArray();
        gl.bindVertexArray(vao);
        vbo(new Float32Array(d)); attribs([[0, 3], [1, 3]], 6);
        vbo(new Float32Array(inst)); attribs([[3, 4], [4, 4]], 8, true);
        gl.bindVertexArray(null);
        return { vao: vao, count: d.length / 6, instances: inst.length / 8 };
    }

    // ------------------------------------------------------------------------------------------------------------
    // Particles: dust behind the trucks, puffs when stone is dumped, crushed stone falling off the conveyors
    // ------------------------------------------------------------------------------------------------------------
    var MAXP = 1400, parts = [], partBuf = new Float32Array(MAXP * 8), partVao = gl.createVertexArray(), partVbo = gl.createBuffer();
    gl.bindVertexArray(partVao);
    gl.bindBuffer(gl.ARRAY_BUFFER, partVbo);
    gl.bufferData(gl.ARRAY_BUFFER, partBuf.byteLength, gl.DYNAMIC_DRAW);
    attribs([[0, 4], [1, 4]], 8);
    gl.bindVertexArray(null);
    function emit(x, y, z, vx, vy, vz, life, size, grow, kind) {
        if (parts.length >= MAXP) return;
        parts.push({ x: x, y: y, z: z, vx: vx, vy: vy, vz: vz, age: 0, life: life, size: size, grow: grow, kind: kind });
    }

    // ------------------------------------------------------------------------------------------------------------
    // Shadow maps: a static one for the ground, trees, rocks and plant (drawn once) and a dynamic one for the machines.
    // ------------------------------------------------------------------------------------------------------------
    var SUN = norm3([-0.42, 0.78, -0.30]);
    function lightMatrix(cx, cz, half, depth) {
        var c = [cx, 20, cz], e = [cx + SUN[0] * 600, 20 + SUN[1] * 600, cz + SUN[2] * 600];
        return mul(ortho(-half, half, -half, half, 600 - depth, 600 + depth), lookAt(e, c, [0, 1, 0]));
    }
    var LIGHT_S = lightMatrix(0, 0, 250, 420), LIGHT_D = lightMatrix(35, 10, 80, 200);
    function shadowTarget(size) {
        var tex = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, tex);
        gl.texStorage2D(gl.TEXTURE_2D, 1, gl.DEPTH_COMPONENT24, size, size);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_COMPARE_MODE, gl.COMPARE_REF_TO_TEXTURE);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_COMPARE_FUNC, gl.LEQUAL);
        var fb = gl.createFramebuffer();
        gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.TEXTURE_2D, tex, 0);
        gl.drawBuffers([gl.NONE]); gl.readBuffer(gl.NONE);
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        return { tex: tex, fb: fb, size: size };
    }

    // ------------------------------------------------------------------------------------------------------------
    // Animation: excavator dig-swing-dump cycle and the two trucks' load-haul-dump-return cycle
    // ------------------------------------------------------------------------------------------------------------
    var EX_CYCLE = 12;
    var HANDOVER = 9;   // the loaded truck pulls away this many seconds before the next one reaches the loading spot
    var SPEED = 7.0, REV_SPEED = 2.4, STOP = 2.0, DUMP_T = 11;
    var D1 = route1.total / SPEED * 1.25, D2 = route2.total / REV_SPEED * 1.3, D3 = route3.total / SPEED * 1.2;
    var TRAVEL = D1 + STOP + D2 + DUMP_T + D3;
    // The two trucks run half a cycle apart, so truck B arrives TRAVEL - TRUCK_T / 2 seconds after truck A leaves.
    // Setting that to HANDOVER keeps the returning truck well clear of the one still being loaded.
    var TRUCK_T = 2 * (TRAVEL - HANDOVER);
    var LOAD_SPAN = TRUCK_T - TRAVEL;
    var BUCKETS = Math.max(1, Math.floor(LOAD_SPAN / EX_CYCLE)); // bucket loads that fill a truck
    function trapezoid(u, L) {
        // distance along a segment of length L at normalised time u, accelerating over the first and last 20 %
        var a = 0.2, v = L / (1 - a);
        if (u < a) return 0.5 * v / a * u * u;
        if (u > 1 - a) { var w = 1 - u; return L - 0.5 * v / a * w * w; }
        return 0.5 * v * a + v * (u - a);
    }
    function exDumps(t0, t1) {
        // excavator dump moments in (t0, t1]
        var ph = 0.55 * EX_CYCLE;
        return Math.max(0, Math.floor((t1 - ph) / EX_CYCLE) - Math.floor((t0 - ph) / EX_CYCLE));
    }
    function truckLoadingAt(t) {
        for (var k = 0; k < 2; k++) { var tau = ((t + k * TRUCK_T / 2) % TRUCK_T + TRUCK_T) % TRUCK_T; if (tau < LOAD_SPAN) return true; }
        return false;
    }
    function truckState(t, k) {
        var tau = ((t + k * TRUCK_T / 2) % TRUCK_T + TRUCK_T) % TRUCK_T;
        var st = { fill: 0, bed: 0, moving: 0, reverse: false, dist: 0, dumping: 0 };
        var p, lp, start = t - tau;
        var fullLoad = Math.min(1, exDumps(start, start + LOAD_SPAN) / BUCKETS);
        if (tau < LOAD_SPAN) {
            p = along(route1, 0);
            st.fill = Math.min(1, exDumps(start, t) / BUCKETS);
            st.dist = 0;
        } else {
            var u = tau - LOAD_SPAN;
            st.fill = fullLoad;
            if (u < D1) { lp = trapezoid(u / D1, route1.total); p = along(route1, lp); st.dist = lp; st.moving = 1; }
            else if ((u -= D1) < STOP) { p = along(route1, route1.total); st.dist = route1.total; }
            else if ((u -= STOP) < D2) { lp = trapezoid(u / D2, route2.total); p = along(route2, lp); st.reverse = true; st.dist = route1.total - lp; st.moving = 1; }
            else if ((u -= D2) < DUMP_T) {
                p = along(route2, route2.total); st.reverse = true; st.dist = route1.total - route2.total;
                var up = smoothstep(0.5, 4.5, u) * (1 - smoothstep(7.5, 10.5, u));
                st.bed = up * 0.85;
                st.fill = fullLoad * (1 - smoothstep(2.5, 7.0, u));
                st.dumping = (u > 2.5 && u < 7.0) ? 1 : 0;
            } else {
                u -= DUMP_T;
                lp = trapezoid(u / D3, route3.total); p = along(route3, lp); st.dist = route1.total - route2.total + lp; st.moving = 1;
                st.fill = 0;
            }
        }
        st.x = p.x; st.z = p.z;
        st.heading = st.reverse ? Math.atan2(p.dz, -p.dx) : Math.atan2(-p.dz, p.dx);
        return st;
    }
    function ease(x) { return x * x * (3 - 2 * x); }
    // excavator poses: swing, boom, stick, bucket (radians); swing is a world yaw
    function excavatorPose(t) {
        var n = Math.floor(t / EX_CYCLE), u = t / EX_CYCLE - n;
        var dumpT = n * EX_CYCLE + 0.55 * EX_CYCLE;
        var toTruck = truckLoadingAt(dumpT) && truckLoadingAt(dumpT - 3);
        var pile = -PI / 2 + 0.25 * Math.sin(n * 1.7), dumpYaw;
        if (toTruck) {
            var tr = along(route1, 0), hdg = Math.atan2(-tr.dz, tr.dx);
            var bx = tr.x - Math.cos(hdg) * 0.2, bz = tr.z + Math.sin(hdg) * 0.2;
            dumpYaw = Math.atan2(-(bz - EXC[2]), bx - EXC[0]);
        } else dumpYaw = -2.45;
        var keys = [
            [0.00, pile, 0.26, -1.30, 0.35],
            [0.16, pile, 0.20, -1.95, -1.05],
            [0.27, pile, 0.68, -1.75, -1.25],
            [0.46, dumpYaw, 0.62, -1.38, -1.2],
            [0.55, dumpYaw, 0.60, -1.12, 1.0],
            [0.64, dumpYaw, 0.62, -1.15, 0.8],
            [0.85, pile, 0.36, -1.20, 0.4],
            [1.00, pile, 0.26, -1.30, 0.35]
        ];
        for (var i = 0; i < keys.length - 1; i++) {
            if (u <= keys[i + 1][0]) {
                var a = keys[i], b = keys[i + 1], f = ease((u - a[0]) / (b[0] - a[0]));
                return { yaw: lerp(a[1], b[1], f), boom: lerp(a[2], b[2], f), stick: lerp(a[3], b[3], f), bucket: lerp(a[4], b[4], f),
                    carrying: u > 0.15 && u < 0.56, dumpPhase: u, toTruck: toTruck };
            }
        }
        return { yaw: pile, boom: 0.26, stick: -1.3, bucket: 0.35, carrying: false, dumpPhase: u, toTruck: toTruck };
    }

    // ------------------------------------------------------------------------------------------------------------
    // Build everything, then run
    // ------------------------------------------------------------------------------------------------------------
    var terrain, trees, rocks, plant, exc, truck, shS, shD, staticShadowDone = false;
    // Built in small slices (see init) so the sign-in form never stalls while the scene is prepared.
    function* build() {
        yield* compileAll();
        terrain = yield* buildTerrain();
        trees = yield* buildTrees(buildTreeMesh());
        rocks = yield* buildRocks();
        yield;
        plant = buildPlant();
        yield;
        exc = buildExcavator();
        truck = buildTruck();
        shS = shadowTarget(4096);
        shD = shadowTarget(2048);
        terrain.skyVao = gl.createVertexArray();
    }

    var VP, viewW = 1, viewH = 1, camPos = [0, 0, 0], fovy = 52 * PI / 180;
    // The viewer stands on the south-west rim and slowly sways, like a person looking around.
    function cameraFor(t, aspect) {
        var sway = Math.sin(t * 0.045), bob = Math.sin(t * 0.07 + 1.3);
        var e = [CAM[0] + sway * 6, groundAt(CAM[0], CAM[2]) + 16 + bob * 0.8, CAM[2] + sway * 3];
        var c = [-28 + sway * 8, 19, 38 - sway * 3];
        var fy = aspect < 1.2 ? 2 * Math.atan(Math.tan(fovy / 2) * 1.2 / aspect) : fovy;
        if (aspect < 1.2) c = [5, 4, 20];
        // x is east and z is north, so mirror x to view the world the right way round
        return { e: e, fy: fy, vp: chain(perspective(fy, aspect, 0.8, 6000), S(-1, 1, 1), lookAt(e, c, [0, 1, 0])) };
    }
    function setCamera(t) {
        var cam = cameraFor(t, viewW / viewH);
        camPos = cam.e; VP = cam.vp;
        return cam.fy;
    }
    // Where a point at the bottom of the default view meets the ground (for placing the foreground).
    function groundUnderScreen(nx, ny) {
        var cam = cameraFor(0, 1.6), inv = invert(cam.vp);
        function un(z) { var x = inv, w = x[3] * nx + x[7] * ny + x[11] * z + x[15]; var q = xform(x, nx, ny, z); return [q[0] / w, q[1] / w, q[2] / w]; }
        var a = un(-1), b = un(1), d = norm3(sub3(b, a));
        for (var t = 2; t < 400; t += 0.5) {
            var x = cam.e[0] + d[0] * t, y = cam.e[1] + d[1] * t, z = cam.e[2] + d[2] * t;
            if (y < groundAt(x, z)) return [x, z];
        }
        return null;
    }

    function useCommon(pr, vp, t) {
        gl.useProgram(pr.p);
        var u = pr.u;
        if (u.uVP) gl.uniformMatrix4fv(u.uVP, false, vp);
        if (u.uCam) gl.uniform3fv(u.uCam, camPos);
        if (u.uSunDir) gl.uniform3fv(u.uSunDir, SUN);
        if (u.uTime) gl.uniform1f(u.uTime, t);
        if (u.uLightS) gl.uniformMatrix4fv(u.uLightS, false, LIGHT_S);
        if (u.uLightD) gl.uniformMatrix4fv(u.uLightD, false, LIGHT_D);
        if (u.uShadowS) { gl.activeTexture(gl.TEXTURE0); gl.bindTexture(gl.TEXTURE_2D, shS.tex); gl.uniform1i(u.uShadowS, 0); }
        if (u.uShadowD) { gl.activeTexture(gl.TEXTURE1); gl.bindTexture(gl.TEXTURE_2D, shD.tex); gl.uniform1i(u.uShadowD, 1); }
        return u;
    }

    function drawStatic(shadow, vp, t) {
        var u = useCommon(shadow ? progs.terrainSh : progs.terrain, vp, t);
        gl.bindVertexArray(terrain.vao);
        gl.drawElements(gl.TRIANGLES, terrain.count, gl.UNSIGNED_INT, 0);
        u = useCommon(shadow ? progs.treeSh : progs.tree, vp, t);
        gl.bindVertexArray(trees.vao);
        gl.drawArraysInstanced(gl.TRIANGLES, 0, trees.count, trees.instances);
        u = useCommon(shadow ? progs.rockSh : progs.rock, vp, t);
        gl.bindVertexArray(rocks.vao);
        gl.drawArraysInstanced(gl.TRIANGLES, 0, rocks.count, rocks.instances);
        u = useCommon(shadow ? progs.objSh : progs.obj, vp, t);
        gl.uniformMatrix4fv(u.uModel, false, I4);
        gl.bindVertexArray(plant.vao);
        gl.drawArrays(gl.TRIANGLES, 0, plant.count);
        CONVEYORS.forEach(function (c) { gl.bindVertexArray(c.belt.vao); gl.drawArrays(gl.TRIANGLES, 0, c.belt.count); });
    }

    // collect the moving parts as [mesh, matrix] for this frame
    function machineParts(t) {
        var list = [];
        var ey = groundAt(EXC[0], EXC[2]) + 0.05, pose = excavatorPose(t);
        var mBase = chain(T(EXC[0], ey, EXC[2]), RY(-0.25));
        var mHouse = chain(T(EXC[0], ey, EXC[2]), RY(pose.yaw));
        var mBoom = chain(mHouse, T(1.1, 2.9, -0.35), RZ(pose.boom));
        var mStick = chain(mBoom, T(EX_L1, 0, 0), RZ(pose.stick));
        var mBucket = chain(mStick, T(EX_L2, 0, 0), RZ(pose.bucket));
        list.push([exc.base, mBase], [exc.house, mHouse], [exc.boom, mBoom], [exc.stick, mStick], [exc.bucket, mBucket]);
        if (pose.carrying) list.push([exc.load, mBucket]);
        var trucks = [];
        for (var k = 0; k < 2; k++) {
            var s = truckState(t, k), ty = groundAt(s.x, s.z);
            var m = chain(T(s.x, ty + 0.05, s.z), RY(s.heading));
            list.push([truck.body, m]);
            var spin = -s.dist / WHEEL_R;
            [[3.0, 1.95], [3.0, -1.95], [-2.2, 1.85], [-2.2, -1.85]].forEach(function (w) {
                list.push([truck.wheel, chain(m, T(w[0], WHEEL_R, w[1]), RZ(spin))]);
            });
            var mBed = chain(m, T(-3.75, 2.05, 0), RZ(s.bed));
            list.push([truck.bed, mBed]);
            if (s.fill > 0.02) list.push([truck.load, chain(mBed, T(3.6, 0.3, 0), S(1, s.fill, 1), T(-3.6, 0, 0))]);
            s.m = m; s.mBed = mBed;
            trucks.push(s);
        }
        return { list: list, pose: pose, mBucket: mBucket, trucks: trucks };
    }

    function drawParts(parts, shadow, vp, t) {
        var u = useCommon(shadow ? progs.objSh : progs.obj, vp, t);
        for (var i = 0; i < parts.length; i++) {
            gl.uniformMatrix4fv(u.uModel, false, parts[i][1]);
            gl.bindVertexArray(parts[i][0].vao);
            gl.drawArrays(gl.TRIANGLES, 0, parts[i][0].count);
        }
    }

    var lastEmit = 0, prevPose = null;
    function updateParticles(t, dt, scene) {
        if (dt > 0) {
            var i, p;
            // trucks: dust from the rear wheels when moving; stone pouring out when dumping
            scene.trucks.forEach(function (s) {
                if (s.moving && rand() < dt * 26) {
                    var w = xform(s.m, -2.8, 0.4, (rand() - 0.5) * 4.2);
                    emit(w[0], w[1], w[2], (rand() - 0.5) * 0.8, 0.6 + rand() * 0.8, (rand() - 0.5) * 0.8, 4 + rand() * 3, 2.0, 2.2, 0);
                }
                if (s.dumping) {
                    for (var n = 0; n < 3; n++) {
                        var q = xform(s.mBed, -0.2, 0.4 + rand() * 0.8, (rand() - 0.5) * 3.6);
                        var back = xform(s.m, -1, 0, 0), o = xform(s.m, 0, 0, 0);
                        emit(q[0], q[1], q[2], (back[0] - o[0]) * 1.5, -1, (back[2] - o[2]) * 1.5, 1.0, 0.45, 0, 1);
                    }
                    if (rand() < dt * 18) { var r = xform(s.m, -5.5, 1.5, (rand() - 0.5) * 4); emit(r[0], r[1], r[2], (rand() - 0.5), 1.2 + rand(), (rand() - 0.5), 5, 3, 2.5, 0); }
                }
            });
            // excavator: a puff when the bucket opens
            var pose = scene.pose;
            if (prevPose && prevPose.dumpPhase < 0.5 && pose.dumpPhase >= 0.5) {
                for (i = 0; i < 18; i++) { var b = xform(scene.mBucket, 0.2, -0.9, (rand() - 0.5) * 1.4); emit(b[0], b[1] - 1.5, b[2], (rand() - 0.5) * 2, 0.5 + rand() * 1.2, (rand() - 0.5) * 2, 4 + rand() * 2, 2.2, 2.0, 0); }
                for (i = 0; i < 30; i++) { var c = xform(scene.mBucket, 0.2, -0.8, (rand() - 0.5) * 1.3); emit(c[0], c[1], c[2], (rand() - 0.5) * 1.2, -1 - rand() * 2, (rand() - 0.5) * 1.2, 1.2, 0.5, 0, 1); }
            }
            prevPose = pose;
            // conveyors: a steady stream of stone off the head pulley
            CONVEYORS.forEach(function (cv, idx) {
                if (idx === 0) return;
                var dir = norm3(sub3(cv.b, cv.a));
                for (var n = 0; n < 2; n++) if (rand() < dt * 40) emit(cv.b[0] + dir[0] * 0.8 + (rand() - 0.5) * 0.6, cv.b[1] - 0.3, cv.b[2] + dir[2] * 0.8 + (rand() - 0.5) * 0.6, dir[0] * 1.6, 0.3, dir[2] * 1.6, 2.0, 0.38, 0, 1);
                if (rand() < dt * 2.5) emit(cv.b[0], cv.b[1] - 3, cv.b[2], 0.2, 0.5, 0.2, 5, 2.5, 1.6, 0);
            });
            for (i = parts.length - 1; i >= 0; i--) {
                p = parts[i];
                p.age += dt;
                if (p.age > p.life) { parts.splice(i, 1); continue; }
                if (p.kind === 1) {
                    p.vy -= 9.8 * dt;
                    p.x += p.vx * dt; p.y += p.vy * dt; p.z += p.vz * dt;
                    if (p.y < groundAt(p.x, p.z)) { parts.splice(i, 1); continue; }
                } else {
                    p.vx *= 1 - dt * 0.4; p.vz *= 1 - dt * 0.4; p.vy *= 1 - dt * 0.6;
                    p.x += (p.vx + 0.6) * dt; p.y += p.vy * dt; p.z += (p.vz + 0.25) * dt;
                    p.size += p.grow * dt;
                }
            }
        }
        var n = Math.min(parts.length, MAXP);
        for (var j = 0; j < n; j++) {
            var q = parts[j], o = j * 8, life = q.age / q.life;
            partBuf[o] = q.x; partBuf[o + 1] = q.y; partBuf[o + 2] = q.z; partBuf[o + 3] = q.size;
            if (q.kind === 1) { partBuf[o + 4] = 0.50; partBuf[o + 5] = 0.49; partBuf[o + 6] = 0.47; partBuf[o + 7] = 1.0; }
            else { partBuf[o + 4] = 0.80; partBuf[o + 5] = 0.76; partBuf[o + 6] = 0.68; partBuf[o + 7] = 0.32 * (1 - life) * Math.min(1, q.age * 3); }
        }
        return n;
    }

    function resize() {
        var dpr = Math.min(window.devicePixelRatio || 1, 1.5);
        var w = Math.max(1, Math.round(canvas.clientWidth * dpr)), h = Math.max(1, Math.round(canvas.clientHeight * dpr));
        if (canvas.width !== w || canvas.height !== h) { canvas.width = w; canvas.height = h; }
        viewW = w; viewH = h;
    }

    function render(t, dt) {
        resize();
        var fy = setCamera(t);
        gl.enable(gl.DEPTH_TEST);
        gl.enable(gl.CULL_FACE);
        gl.cullFace(gl.BACK);
        gl.frontFace(gl.CCW);

        var scene = machineParts(t);

        // shadow passes
        gl.disable(gl.CULL_FACE);
        gl.enable(gl.POLYGON_OFFSET_FILL);
        gl.polygonOffset(2.0, 4.0);
        if (!staticShadowDone) {
            gl.bindFramebuffer(gl.FRAMEBUFFER, shS.fb);
            gl.viewport(0, 0, shS.size, shS.size);
            gl.clear(gl.DEPTH_BUFFER_BIT);
            drawStatic(true, LIGHT_S, t);
            staticShadowDone = true;
        }
        gl.bindFramebuffer(gl.FRAMEBUFFER, shD.fb);
        gl.viewport(0, 0, shD.size, shD.size);
        gl.clear(gl.DEPTH_BUFFER_BIT);
        drawParts(scene.list, true, LIGHT_D, t);
        gl.disable(gl.POLYGON_OFFSET_FILL);

        // main pass
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        gl.viewport(0, 0, viewW, viewH);
        gl.clearColor(0.6, 0.7, 0.85, 1);
        gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
        gl.disable(gl.CULL_FACE);
        drawStatic(false, VP, t);
        drawParts(scene.list, false, VP, t);

        // sky fills whatever is left (drawn at the far plane)
        gl.depthFunc(gl.LEQUAL);
        var u = useCommon(progs.sky, VP, t);
        gl.uniformMatrix4fv(u.uInvVP, false, invert(VP));
        gl.bindVertexArray(terrain.skyVao);
        gl.drawArrays(gl.TRIANGLES, 0, 3);
        gl.depthFunc(gl.LESS);

        // particles
        var n = updateParticles(t, dt, scene);
        if (n) {
            gl.enable(gl.BLEND);
            gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
            gl.depthMask(false);
            u = useCommon(progs.part, VP, t);
            gl.uniform1f(u.uScale, viewH / (2 * Math.tan(fy / 2)));
            gl.bindVertexArray(partVao);
            gl.bindBuffer(gl.ARRAY_BUFFER, partVbo);
            gl.bufferSubData(gl.ARRAY_BUFFER, 0, partBuf, 0, n * 8);
            gl.drawArrays(gl.POINTS, 0, n);
            gl.depthMask(true);
            gl.disable(gl.BLEND);
        }
        gl.bindVertexArray(null);
    }

    // ------------------------------------------------------------------------------------------------------------
    // Run loop: about 30 frames a second, paused when the tab is hidden, the user pauses it, or reduced motion is set.
    // ------------------------------------------------------------------------------------------------------------
    var reduce = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    var playing = !reduce, simTime = Number(canvas.getAttribute('data-start-time')) || 46, lastReal = 0, raf = 0, ready = false;

    function frame(now) {
        raf = 0;
        if (!playing || document.hidden) return;
        var dt = lastReal ? Math.min((now - lastReal) / 1000, 0.1) : 0;
        if (lastReal && dt < 1 / 32) { raf = requestAnimationFrame(frame); return; }
        lastReal = now;
        simTime += dt;
        render(simTime, dt);
        raf = requestAnimationFrame(frame);
    }
    function start() { if (!raf && playing && ready) { lastReal = 0; raf = requestAnimationFrame(frame); } }
    function setPlaying(on) {
        playing = on;
        if (toggle) {
            toggle.querySelector('[data-label]').textContent = on ? 'Pause animation' : 'Play animation';
        }
        if (on) start(); else if (raf) { cancelAnimationFrame(raf); raf = 0; }
    }
    if (toggle) toggle.addEventListener('click', function () { setPlaying(!playing); });
    document.addEventListener('visibilitychange', function () { if (!document.hidden) start(); });
    window.addEventListener('resize', function () { if (!playing && ready) render(simTime, 0); });
    canvas.addEventListener('webglcontextlost', function (e) { e.preventDefault(); setPlaying(false); fail('WebGL context lost'); });

    function fail(e) {
        root.classList.add('smog-quarry--unsupported');
        if (caption) caption.hidden = true;
        if (window.console) console.warn('Quarry backdrop disabled:', e && e.message ? e.message : e);
    }
    function init() {
        var gen = build();
        (function slice() {
            try {
                var t0 = Date.now(), r;
                do { r = gen.next(); } while (!r.done && Date.now() - t0 < 10);
                if (!r.done) { setTimeout(slice, 0); return; }
                // warm the particle streams so the first frame is not empty
                for (var i = 0; i < 90; i++) updateParticles(simTime - 3 + i / 30, 1 / 30, machineParts(simTime - 3 + i / 30));
                ready = true;
                render(simTime, 0);
                root.classList.add('smog-quarry--ready');
                if (caption) caption.hidden = false;
                setPlaying(playing);
            } catch (e) { fail(e); }
        })();
    }
    // Build after the sign-in form is interactive.
    if (document.readyState === 'complete') setTimeout(init, 30);
    else window.addEventListener('load', function () { setTimeout(init, 30); });
})();
