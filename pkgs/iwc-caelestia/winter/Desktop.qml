pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

Scope {
    id: desktop
    property bool editing: false
    property color accent: "#c5c6ff"
    property var state: ({})
    property var pointer: null
    FileView {
        path: Quickshell.env("XDG_RUNTIME_DIR") + "/iwc-" + Quickshell.env("WAYLAND_DISPLAY") + ".pointer"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: { try { desktop.pointer = JSON.parse(text()) } catch (_) {} }
    }
    readonly property var defaults: ({minimap:true,clock:true,music:true,calendar:false,system:false,uptime:false,year:false,density:2,side:0,places:{}})
    property var prefs: defaults
    readonly property var cards: ["clock","music","calendar","system","uptime","year"]
    readonly property var labels: ({
        snow: "Снег поверх окон", clock: "Часы и дата", music: "Текущий трек",
        calendar: "Календарь", system: "CPU и память", uptime: "Время работы",
        year: "Прогресс года", minimap: "Миникарта холста", settings: "Готово"
    })
    function corner(key) {
        return prefs.places?.[key] ?? (key==="minimap" ? 3 : ["clock","music"].includes(key) ? prefs.side : 1)
    }
    readonly property string home: Quickshell.env("HOME")
    function action(name) {
        const p = Object.assign({}, prefs)
        switch (name) {
            case "settings": editing = !editing; return
            case "minimap": case "calendar": case "system": case "uptime": case "year": case "clock": case "music": p[name] = !p[name]; break
            case "snow": p.density = (p.density+1)%4; break
            case "position":
                p.side = (p.side+1)%4
                p.places = {}
                for (const k of cards.concat(["minimap"])) p.places[k] = (corner(k)+1)%4
                break
            case "reset": Object.assign(p,defaults); break
            default:
                if (name!=="place-minimap" && (!name.startsWith("place-") || !cards.includes(name.slice(6)))) return
                const k = name.slice(6)
                p.places=Object.assign({},p.places)
                p.places[k]=(corner(k)+1)%4
        }
        prefs = p
        config.setText(JSON.stringify(p,null,2)+"\n")
    }

    IpcHandler {
        target: "desktop"
        function action(name: string): string { desktop.action(name); return status() }
        function status(): string { return JSON.stringify(Object.assign({},desktop.prefs,{editing:desktop.editing, paused:panels.instances.filter(p => p.covered).map(p => p.modelData.name)})) }
    }
    FileView {
        id: config
        path: desktop.home + "/.config/caelestia/desktop.json"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            try {
                const p = JSON.parse(text())
                // Keep saved positions without restoring retired widgets.
                const current = Object.assign({}, desktop.defaults, {places: {}})
                const valid = v => Number.isInteger(v) && v >= 0 && v <= 3
                for (const k of ["side", "density"])
                    if (valid(p[k])) current[k] = p[k]
                for (const k of desktop.cards.concat(["minimap"])) {
                    if (typeof p[k] === "boolean") current[k] = p[k]
                    if (valid(p.places?.[k])) current.places[k] = p.places[k]
                }
                desktop.prefs = current
            } catch (_) {}
        }
    }
    FileView {
        path: desktop.home + "/.local/state/caelestia/scheme.json"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            try {
                const hex = JSON.parse(text()).colours.primary
                if (/^[A-Fa-f0-9]{6}$/.test(hex)) {
                    const c = Qt.color("#" + hex)
                    desktop.accent = c.hslLightness < .7 ? Qt.hsla(c.hslHue,c.hslSaturation,.82,1) : c
                }
            } catch (_) {}
        }
    }
    FileView {
        path: Quickshell.env("XDG_RUNTIME_DIR") + "/iwc-" + Quickshell.env("WAYLAND_DISPLAY") + ".json"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: { try { desktop.state = JSON.parse(text()) } catch (_) {} }
    }

    Variants {
        id: panels
        model: Quickshell.screens
        PanelWindow {
            id: panel
            required property ShellScreen modelData
            readonly property var monitor: desktop.state.monitors?.find(m => m.name === modelData.name)
            readonly property bool covered: desktop.state.clients?.some(c => c.monitor === modelData.name && c.fullscreen && (monitor?.tags & c.tags)) ?? false
            screen: modelData
            anchors { left:true; top:true; right:true; bottom:true }
            WlrLayershell.namespace: "caelestia-winter"
            WlrLayershell.exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Bottom
            color: "transparent"
            mask: Region {}
            Widgets {
                anchors.fill: parent
                prefs: desktop.prefs
                names: desktop.cards
                accent: desktop.accent
            }
        }
    }

    Variants {
        model: Quickshell.screens
        PanelWindow {
            id: snowLayer
            required property ShellScreen modelData
            readonly property var monitor: desktop.state.monitors?.find(m => m.name === modelData.name)
            readonly property var clients: desktop.state.clients?.filter(c => c.monitor === modelData.name && (monitor?.tags & c.tags)) ?? []
            screen: modelData
            visible: desktop.prefs.density>0 && !clients.some(c=>c.fullscreen)
            anchors { left:true; top:true; right:true; bottom:true }
            WlrLayershell.namespace: "caelestia-snow"
            WlrLayershell.exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Top
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            color: "transparent"
            mask: Region {}
            Snow {
                anchors.fill: parent
                density: desktop.prefs.density
                paused: !snowLayer.visible
                clients: snowLayer.clients
                pointer: desktop.pointer && snowLayer.monitor ?
                    [desktop.pointer[0]-snowLayer.monitor.x,desktop.pointer[1]-snowLayer.monitor.y] : null
                monitor: snowLayer.monitor
            }
        }
    }

    Variants {
        model: Quickshell.screens
        Minimap {
            required property ShellScreen modelData
            screen: modelData
            monitor: desktop.state.monitors?.find(m => m.name === modelData.name)
            clients: (desktop.state.clients?.filter(c => c.monitor === modelData.name && (monitor?.tags & c.tags)) ?? [])
                .sort((a,b) => b.stack-a.stack)
            visible: desktop.prefs.minimap && !!monitor?.canvas && !clients.some(c => c.fullscreen)
            corner: desktop.corner("minimap")
            accent: desktop.accent
        }
    }

    PanelWindow {
        id: dialog
        visible: desktop.editing
        screen: Quickshell.screens.find(s => desktop.state.monitors?.some(m => m.focused && m.name === s.name)) ?? Quickshell.screens[0]
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "caelestia-desktop-settings"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
        WlrLayershell.exclusionMode: ExclusionMode.Ignore
        implicitWidth: 454
        implicitHeight: frame.height + 32
        color: "transparent"
        onVisibleChanged: if (visible) intro.restart()
        Rectangle {
            id: frame
            anchors.centerIn: parent
            width: 418; height: options.implicitHeight + 40; radius: 32
            color: "#fa201f2c"
            border.color: "#40fafaff"
            focus: true
            Keys.onEscapePressed: desktop.editing = false
            Spring { id: intro; target: frame; property: "scale"; from: 0.81; to: 1 }
            Column {
                id: options
                x: 20; y: 20
                spacing: 6
                Text {
                    text: "Рабочий стол"
                    color: "#f7f5ff"; leftPadding: 8; font.pixelSize: 24; font.weight: Font.DemiBold
                    height: 48
                }
                Repeater {
                    model: ["snow"].concat(desktop.cards,["minimap","settings"])
                    Rectangle {
                        id: option
                        required property string modelData
                        required property int index
                        readonly property bool last: modelData === "settings"
                        readonly property bool card: !last && index>0
                        width: 378; height: 44; radius: 16
                        color: last ? desktop.accent : hit.containsMouse ? "#47445c" : "#302f40"
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            x: option.last ? (parent.width-width)/2 : 16
                            text: desktop.labels[option.modelData]
                            font.pixelSize: 16
                            font.weight: Font.Medium
                            color: option.last ? "#211f30" : "#fcfaff"
                        }
                        Text {
                            anchors { right:parent.right; rightMargin:option.card ? 166 : 16; verticalCenter:parent.verticalCenter }
                            text: option.last ? "" : option.index === 0 ? ["Выкл","Редкий","Умеренный","Густой"][desktop.prefs.density] :
                                desktop.prefs[option.modelData] ? "Вкл" : "Выкл"
                            color: desktop.accent; font.pixelSize: 15
                        }
                        MouseArea {
                            id: hit
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: desktop.action(option.modelData)
                        }
                        Rectangle {
                            anchors { right:parent.right; rightMargin:7; verticalCenter:parent.verticalCenter }
                            visible: option.card
                            width: 145; height: 35; radius: 12
                            color: place.containsMouse ? "#605c78" : "#444257"
                            Text {
                                anchors.centerIn: parent
                                text: ["↖ Слева вверху","↗ Справа вверху","↙ Слева внизу","↘ Справа внизу"][desktop.corner(option.modelData)]
                                color: "#efedff"; font.pixelSize: 14
                            }
                            MouseArea {
                                id: place
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: desktop.action("place-"+option.modelData)
                            }
                        }
                    }
                }
            }
        }
    }
}
