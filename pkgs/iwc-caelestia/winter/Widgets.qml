pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Services.Mpris
import Quickshell.Io

Item {
    id: widgets
    required property var prefs
    required property color accent
    readonly property var song: Mpris.players.values.find(p => p.isPlaying && p.trackTitle.length > 0) ?? null
    readonly property date today: clock.date
    readonly property int days: Math.ceil((Date.UTC(today.getFullYear()+1,0,1)-Date.UTC(today.getFullYear(),today.getMonth(),today.getDate()))/86400000)
    readonly property string unit: days === 1 ? "day" : "days"
    readonly property string dayLabel: Qt.locale("en_US").toString(today, "dddd, MMMM d")
    readonly property var names: ["clock","countdown","music","calendar","system","uptime","year"]
    readonly property var sizes: [155,78,78,256,123,78,90]
    readonly property real yearPart: 1 - days/((Date.UTC(today.getFullYear()+1,0,1)-Date.UTC(today.getFullYear(),0,1))/86400000)
    readonly property int firstDay: (new Date(today.getFullYear(),today.getMonth(),1).getDay()+6)%7
    readonly property int monthDays: new Date(today.getFullYear(),today.getMonth()+1,0).getDate()
    property real cpu: 0
    property real ram: 0
    property string uptime: "…"
    property double previousTotal: 0
    property double previousIdle: 0
    function corner(key) {
        return prefs.places?.[key] ?? (["calendar","system","uptime","year"].includes(key) ? 1 : prefs.side)
    }
    function offsetFor(pos, end) {
        let v = 0
        for (let i=0; i<end; ++i) {
            const k = names[i]
            if (prefs[k] && (k!=="music" || song) && corner(k)===pos) v+=sizes[i]+10
        }
        return v
    }
    function zoomFor(pos) {
        const c = pos%2
        return Math.min(1,(height-90)/Math.max(1,offsetFor(c,names.length)+offsetFor(c+2,names.length)), (width-145)/650)
    }

    Timer {
        interval: 3000
        running: widgets.prefs.system || widgets.prefs.uptime
        triggeredOnStart: true
        repeat: true
        onTriggered: stats.running = true
    }
    Process {
        id: stats
        command: ["awk", "/^cpu /{print $2+$3+$4+$5+$6+$7+$8+$9,$5+$6} /^MemTotal:/{print $2} /^MemAvailable:/{print $2} FILENAME==\"/proc/uptime\"{print int($1)}", "/proc/stat","/proc/meminfo","/proc/uptime"]
        stdout: StdioCollector {
            onStreamFinished: {
                const a=text.trim().split(/\s+/).map(Number)
                if (a.length!==5 || a.some(n=>!isFinite(n))) return
                const delta=a[0]-widgets.previousTotal
                if (delta>0) widgets.cpu=Math.min(1,Math.max(0,1-(a[1]-widgets.previousIdle)/delta))
                widgets.previousTotal=a[0]
                widgets.previousIdle=a[1]
                widgets.ram=1-a[3]/a[2]
                widgets.uptime=(a[4]>=86400 ? Math.floor(a[4]/86400)+"d " : "")+Math.floor(a[4]/3600)%24+"h "+Math.floor(a[4]/60)%60+"m"
            }
        }
    }
    SystemClock { id: clock; precision: SystemClock.Minutes }

    component Label: Text {
        font.family: "Noto Sans"
        color: "#fcfcff"
        font.pixelSize: 16
        font.weight: Font.Medium
        elide: Text.ElideRight
    }
    component Glass: Rectangle {
        required property string key
        readonly property bool shown: widgets.prefs[key] && (key!=="music" || widgets.song!==null)
        readonly property int side: widgets.corner(key)
        readonly property real factor: Math.max(.25,widgets.zoomFor(side))
        readonly property real offset: widgets.offsetFor(side,widgets.names.indexOf(key))
        x: side%2 ? widgets.width-width*factor-Math.max(30,widgets.width*.05) : Math.max(82,widgets.width*.055)
        y: side>1 ? widgets.height-44-(widgets.offsetFor(side,widgets.names.length)-offset)*factor : Math.min(widgets.height*.1,Math.max(44,widgets.height-50-widgets.offsetFor(side,widgets.names.length)*factor))+offset*factor
        Behavior on x { Spring {} }
        Behavior on y { Spring {} }
        transformOrigin: Item.TopLeft
        required property int fullHeight
        id: glass
        property real reveal: 0
        Component.onCompleted: reveal = Qt.binding(() => glass.shown ? 1 : 0)
        Behavior on reveal { Spring { entering: glass.shown } }
        visible: reveal > 0
        opacity: Math.min(1, reveal * 1.5)
        scale: factor * (0.90 + 0.10 * reveal)
        height: fullHeight
        width: 312
        clip: true
        color: "#a1202133"
        border.width: 1
        border.color: "#35faf8ff"
        radius: 26
    }

        Glass {
            key: "clock"
            fullHeight: 155
            Label {
                anchors.horizontalCenter: parent.horizontalCenter
                y: 1
                text: Qt.formatDateTime(widgets.today, "HH:mm")
                font.pixelSize: 79
                font.weight: Font.DemiBold
                font.letterSpacing: -3
            }
            Label {
                anchors.horizontalCenter: parent.horizontalCenter
                y: 105
                color: widgets.accent
                font.pixelSize: 18
                text: widgets.dayLabel
            }
        }
        Glass {
            key: "countdown"
            fullHeight: 78
            Rectangle {
                x: 17; y: 15; width: 48; height: 48; radius: 24
                color: widgets.accent
                Label {
                    anchors.centerIn: parent
                    text: "❄"
                    font.pixelSize: 29
                    color: "#252139"
                }
            }
            Label { x: 81; y: 14; text: "Until New Year"; font.pixelSize: 14; color: widgets.accent }
            Label { x: 81; y: 32; text: widgets.days + " " + widgets.unit; font.pixelSize: 22; font.weight: Font.DemiBold }
        }
        Glass {
            key: "music"
            fullHeight: 78
            Row {
                x: 22; y: 21; height: 36; spacing: 4
                Repeater {
                    model: [12,22,32,17,25]
                    Rectangle {
                        required property int modelData
                        anchors.verticalCenter: parent.verticalCenter
                        width: 4; height: modelData; radius: 2; color: widgets.accent
                    }
                }
            }
            Label { x: 81; y: 15; width: 213; text: widgets.song?.trackTitle ?? "" }
            Label { x: 81; y: 40; width: 213; text: widgets.song?.trackArtist || widgets.song?.identity || ""; color: widgets.accent; font.pixelSize: 14 }
        }
        Glass {
            key: "calendar"
            fullHeight: 256
            Label {
                x: 23; y: 15
                text: Qt.locale("en_US").toString(widgets.today, "MMMM yyyy")
                font.pixelSize: 20; font.weight: Font.DemiBold
            }
            Grid {
                x: 23; y: 50; columns: 7
                Repeater {
                    model: 49
                    Item {
                        id: cell
                        required property int index
                        readonly property int day: index-6-widgets.firstDay
                        readonly property bool current: day === widgets.today.getDate()
                        width: 38; height: 27
                        Rectangle {
                            anchors.centerIn: parent
                            visible: cell.current
                            color: widgets.accent
                            width: 26; height: 26; radius: 13
                        }
                        Label {
                            anchors.centerIn: parent
                            font.pixelSize: cell.index<7 ? 12 : 14
                            color: cell.current ? "#19192c" : cell.index<7 || cell.index%7>4 ? widgets.accent : "#fafaff"
                            text: cell.index < 7 ? ["Mo","Tu","We","Th","Fr","Sa","Su"][cell.index] :
                                  cell.day>0 && cell.day<=widgets.monthDays ? cell.day : ""
                        }
                    }
                }
            }
        }
        Glass {
            key: "system"
            fullHeight: 123
            Column {
                x: 22; y: 15; spacing: 10
                Repeater {
                    model: 2
                    Item {
                        id: gauge
                        required property int index
                        readonly property real ratio: index ? widgets.ram : widgets.cpu
                        width: 268; height: 41
                        Label { text: gauge.index ? "Memory" : "CPU"; font.pixelSize: 15 }
                        Label { anchors.right: parent.right; text: Math.round(gauge.ratio*100)+"%"; color: widgets.accent }
                        Rectangle {
                            y: 29; width: 268; height: 7; radius: 4; color: "#40ffffff"
                            Rectangle {
                                width: parent.width*gauge.ratio; height: 7; radius: 4
                                color: widgets.accent
                                Behavior on width { NumberAnimation { duration: 360; easing.type: Easing.OutCubic } }
                            }
                        }
                    }
                }
            }
        }
        Glass {
            key: "uptime"
            fullHeight: 78
            Label { x: 22; y: 26; text: "Uptime"; color: widgets.accent }
            Label { anchors.right: parent.right; anchors.rightMargin: 22; y: 20; text: widgets.uptime; font.pixelSize: 23; font.weight: Font.DemiBold }
        }
        Glass {
            key: "year"
            fullHeight: 90
            Label { x: 22; y: 17; text: widgets.today.getFullYear()+" in progress" }
            Label { anchors.right: parent.right; anchors.rightMargin: 22; y: 17; color: widgets.accent; text: (widgets.yearPart*100).toFixed(1)+"%" }
            Row {
                x: 22; y: 53; spacing: 4
                Repeater {
                    model: 34
                    Rectangle {
                        required property int index
                        width: 4; height: 16; radius: 2
                        color: index < Math.round(34*widgets.yearPart) ? widgets.accent : "#40ffffff"
                    }
                }
            }
        }
}
