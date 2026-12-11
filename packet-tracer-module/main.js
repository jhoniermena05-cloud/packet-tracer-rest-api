// =====================================================================
//  PT API Bridge - Script Engine (pegar en la pestaña "Script Engine"
//  del Script Module de Packet Tracer, como archivo main.js)
// =====================================================================
//  Escrito en ES5 a proposito: el Script Engine de PT es un motor Qt.
// =====================================================================

var __ptapiView = null;

function main() {
    __ptapiView = webViewManager.createWebView("PT API Bridge", "this-sm:bridge.htm", 380, 230);
    __ptapiView.show();
}

function cleanUp() {
    if (__ptapiView) {
        try { __ptapiView.close(); } catch (e) {}
        __ptapiView = null;
    }
}

// ---------------------------------------------------------------------
//  Catalogos (valores tomados de la documentacion IPC de PT 9.0)
// ---------------------------------------------------------------------
var PTAPI_DEVICE_TYPES = {
    router: 0, "switch": 1, cloud: 2, bridge: 3, hub: 4, repeater: 5,
    coaxialsplitter: 6, accesspoint: 7, pc: 8, server: 9, printer: 10,
    wirelessrouter: 11, ipphone: 12, dslmodem: 13, cablemodem: 14,
    multilayerswitch: 16, switch3650: 17, laptop: 18, tablet: 19, pda: 20,
    wirelessenddevice: 21, wiredenddevice: 22, tv: 23, homevoip: 24,
    analogphone: 25, asa: 27, ioe: 28, homegateway: 29, celltower: 31,
    centralofficeserver: 32, ciscoaccesspoint: 33, sniffer: 35, mcu: 36,
    sbc: 37, thing: 38, wlc: 41, networkcontroller: 50
};

var PTAPI_LINK_TYPES = {
    straight: 8100, cross: 8101, rollover: 8102, fiber: 8103, phone: 8104,
    cable: 8105, serial: 8106, auto: 8107, console: 8108, wireless: 8109,
    coaxial: 8110, octal: 8111, cellular: 8112, usb: 8113, customio: 8114
};

function __ptapiReverse(map, value) {
    for (var k in map) { if (map[k] === value) return k; }
    return value;
}

function __ptapiResolve(map, value, what) {
    if (typeof value === "number") return value;
    var key = String(value).toLowerCase().replace(/[\s_\-]/g, "");
    if (map.hasOwnProperty(key)) return map[key];
    var n = parseInt(value, 10);
    if (!isNaN(n)) return n;
    throw new Error(what + " desconocido: " + value);
}

// ---------------------------------------------------------------------
//  Serializacion segura de lo que devuelve la IPC
// ---------------------------------------------------------------------
function __ptapiSer(v, depth) {
    depth = depth || 0;
    if (v === null || v === undefined) return null;
    var t = typeof v;
    if (t === "string" || t === "number" || t === "boolean") return v;
    if (t === "function") return "[function]";
    if (depth > 6) return String(v);
    if (Object.prototype.toString.call(v) === "[object Array]" || (typeof v.length === "number" && t === "object" && v.length >= 0 && v[0] !== undefined)) {
        var arr = [];
        for (var i = 0; i < v.length; i++) arr.push(__ptapiSer(v[i], depth + 1));
        return arr;
    }
    var out = {}, any = false;
    for (var k in v) {
        try {
            if (typeof v[k] === "function") continue;
            out[k] = __ptapiSer(v[k], depth + 1);
            any = true;
        } catch (e) {}
    }
    return any ? out : String(v);
}

// Punto de entrada que usa bridge.htm: evalua codigo y devuelve JSON.
function __ptapi_run(code) {
    try {
        var value = (0, eval)(code);
        return JSON.stringify({ ok: true, value: __ptapiSer(value) });
    } catch (e) {
        return JSON.stringify({ ok: false, error: String(e) + (e && e.stack ? "\n" + e.stack : "") });
    }
}

// ---------------------------------------------------------------------
//  Helpers de alto nivel (los usa el servidor REST)
// ---------------------------------------------------------------------
function __ptapiLw() { return ipc.appWindow().getActiveWorkspace().getLogicalWorkspace(); }
function __ptapiNet() { return ipc.network(); }

function __ptapiDev(name) {
    var d = __ptapiNet().getDevice(name);
    if (!d) throw new Error("No existe el dispositivo: " + name);
    return d;
}

function __ptapiTry(fn) { try { return fn(); } catch (e) { return null; } }

function __ptapiPortInfo(p) {
    var info = { name: __ptapiTry(function () { return p.getName(); }) };
    info.up = __ptapiTry(function () { return p.isPortUp(); });
    info.mac = __ptapiTry(function () { return String(p.getMacAddress()); });
    var ip = __ptapiTry(function () { return p.getIpAddress(); });
    if (ip !== null && ip !== undefined && String(ip) !== "0.0.0.0") {
        info.ip = String(ip);
        info.mask = __ptapiTry(function () { return String(p.getSubnetMask()); });
    }
    var link = __ptapiTry(function () { return p.getLink(); });
    if (link) {
        info.linked = true;
        var other = __ptapiTry(function () {
            var a = link.getPort1(), b = link.getPort2();
            var o = (a.getName() === p.getName() && a.getOwnerDevice().getName() === p.getOwnerDevice().getName()) ? b : a;
            return o.getOwnerDevice().getName() + ":" + o.getName();
        });
        if (other) info.connectedTo = other;
    } else {
        info.linked = false;
    }
    return info;
}

function __ptapiDeviceInfo(d, withPorts) {
    var info = {
        name: d.getName(),
        model: __ptapiTry(function () { return d.getModel(); }),
        type: __ptapiReverse(PTAPI_DEVICE_TYPES, __ptapiTry(function () { return d.getType(); })),
        x: __ptapiTry(function () { return d.getXCoordinate(); }),
        y: __ptapiTry(function () { return d.getYCoordinate(); }),
        power: __ptapiTry(function () { return d.getPower(); })
    };
    if (withPorts) {
        info.ports = [];
        var n = __ptapiTry(function () { return d.getPortCount(); }) || 0;
        for (var i = 0; i < n; i++) info.ports.push(__ptapiPortInfo(d.getPortAt(i)));
    }
    return info;
}

var __ptapi = {
    catalog: function () {
        return { deviceTypes: PTAPI_DEVICE_TYPES, linkTypes: PTAPI_LINK_TYPES, version: ipc.appWindow().getVersion() };
    },

    listDevices: function (withPorts) {
        var net = __ptapiNet(), out = [];
        for (var i = 0; i < net.getDeviceCount(); i++) out.push(__ptapiDeviceInfo(net.getDeviceAt(i), !!withPorts));
        return out;
    },

    getDevice: function (name) {
        return __ptapiDeviceInfo(__ptapiDev(name), true);
    },

    addDevice: function (type, model, x, y, name) {
        var t = __ptapiResolve(PTAPI_DEVICE_TYPES, type, "Tipo de dispositivo");
        var created = __ptapiLw().addDevice(t, model, x || 100, y || 100);
        if (!created) throw new Error("PT no pudo crear el dispositivo (revisa tipo/modelo): " + type + " / " + model);
        var d = __ptapiNet().getDevice(created);
        if (name && name !== created) { d.setName(name); created = name; }
        __ptapiTry(function () { if (d.skipBoot) d.skipBoot(); });
        return __ptapiDeviceInfo(d, true);
    },

    removeDevice: function (name) {
        return __ptapiLw().removeDevice(name);
    },

    renameDevice: function (name, newName) {
        __ptapiDev(name).setName(newName);
        return newName;
    },

    moveDevice: function (name, x, y) {
        return __ptapiDev(name).moveToLocation(x, y);
    },

    setPower: function (name, on) {
        __ptapiDev(name).setPower(!!on);
        return !!on;
    },

    listLinks: function () {
        var net = __ptapiNet(), out = [];
        for (var i = 0; i < net.getLinkCount(); i++) {
            var l = net.getLinkAt(i);
            var item = { type: __ptapiReverse(PTAPI_LINK_TYPES, __ptapiTry(function () { return l.getConnectionType(); })) };
            __ptapiTry(function () {
                var a = l.getPort1(), b = l.getPort2();
                item.device1 = a.getOwnerDevice().getName(); item.port1 = a.getName();
                item.device2 = b.getOwnerDevice().getName(); item.port2 = b.getName();
            });
            out.push(item);
        }
        return out;
    },

    addLink: function (dev1, port1, dev2, port2, type) {
        var t = __ptapiResolve(PTAPI_LINK_TYPES, type || "auto", "Tipo de cable");
        var ok = __ptapiLw().createLink(dev1, port1, dev2, port2, t);
        if (!ok) throw new Error("PT rechazo el enlace " + dev1 + ":" + port1 + " <-> " + dev2 + ":" + port2 + " (puerto ocupado, nombre de puerto invalido o cable incompatible)");
        return true;
    },

    deleteLink: function (dev, port) {
        return __ptapiLw().deleteLink(dev, port);
    },

    // Comandos IOS (routers/switches Cisco). Devuelve la salida de cada comando.
    // mode: "" (modo actual), "user", "enable" o "global".
    cli: function (name, commands, mode) {
        var d = __ptapiDev(name);
        __ptapiTry(function () { if (d.isBooting && d.isBooting()) d.skipBoot(); });
        // Responder "no" al "initial configuration dialog" de routers nuevos
        __ptapiTry(function () {
            var prompt = String(d.getCommandLine().getPrompt() || "");
            if (/yes\/no/i.test(prompt)) d.getCommandLine().enterCommand("no");
        });
        if (typeof commands === "string") commands = commands.split(/\r?\n/);
        var results = [];
        for (var i = 0; i < commands.length; i++) {
            var cmd = commands[i];
            if (cmd === null || cmd === undefined || String(cmd).replace(/\s/g, "") === "") continue;
            var r = d.enterCommand(String(cmd), mode || "");
            var status = null, output = null;
            if (r && r.length !== undefined && r.length >= 2) { status = r[0]; output = r[1]; }
            else if (r && r.first !== undefined) { status = r.first; output = r.second; }
            else { output = __ptapiSer(r); }
            results.push({ command: String(cmd), status: status, ok: status === 0 || status === null, output: output });
        }
        return results;
    },

    // IP estatica en un puerto de PC/Server/Laptop
    setIp: function (name, portName, ip, mask, gateway) {
        var d = __ptapiDev(name);
        var p = portName ? d.getPort(portName) : d.getPortAt(0);
        if (!p) throw new Error("Puerto no encontrado: " + portName);
        __ptapiTry(function () { p.setDhcpClientFlag(false); });
        p.setIpSubnetMask(ip, mask);
        if (gateway) d.setDefaultGateway(gateway);
        return __ptapiPortInfo(p);
    },

    setDhcp: function (name, portName, on) {
        var d = __ptapiDev(name);
        var p = portName ? d.getPort(portName) : d.getPortAt(0);
        p.setDhcpClientFlag(on !== false);
        return __ptapiPortInfo(p);
    },

    // Terminal "Command Prompt" de PCs (ping, ipconfig, tracert...).
    // La salida llega de forma asincrona: usar terminalRead despues.
    terminalSend: function (name, command) {
        var line = __ptapiDev(name).getCommandLine();
        __ptapiWatchTerminal(name, line);
        line.enterCommand(command);
        return true;
    },

    terminalRead: function (name, clear) {
        var buf = __ptapiTermBuf[name] || "";
        if (clear !== false) __ptapiTermBuf[name] = "";
        var prompt = __ptapiTry(function () { return __ptapiDev(name).getCommandLine().getPrompt(); });
        return { output: buf, prompt: prompt };
    },

    fileNew: function () { return ipc.appWindow().fileNew(false); },
    fileOpen: function (path) { return __ptapiSer(ipc.appWindow().fileOpen(path)); },
    fileSave: function (path) {
        if (path) { ipc.appWindow().fileSaveAsNoPrompt(path, true); return path; }
        return ipc.appWindow().fileSave();
    }
};

var __ptapiTermBuf = {};
var __ptapiTermWatched = {};

function __ptapiWatchTerminal(name, line) {
    if (__ptapiTermWatched[name]) return;
    __ptapiTermWatched[name] = true;
    if (__ptapiTermBuf[name] === undefined) __ptapiTermBuf[name] = "";
    line.registerEvent("outputWritten", null, function (src, args) {
        var text = "";
        for (var k in args) { if (typeof args[k] === "string") { text = args[k]; break; } }
        __ptapiTermBuf[name] = (__ptapiTermBuf[name] || "") + text;
    });
}
