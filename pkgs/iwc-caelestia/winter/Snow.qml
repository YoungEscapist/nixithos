pragma ComponentBehavior: Bound
import QtQuick

Item {
    id: sky
    required property int density
    required property bool paused
    required property var clients
    required property var monitor
    property double last: 0
    required property var pointer
    property var ledges: []
    property var deposits: ({})
    onClientsChanged: Qt.callLater(rebuild)
    onMonitorChanged: Qt.callLater(rebuild)
    onWidthChanged: Qt.callLater(rebuild)
    onHeightChanged: Qt.callLater(rebuild)
    onPausedChanged: Qt.callLater(rebuild)
    Component.onCompleted: Qt.callLater(rebuild)

    // One sample per logical pixel. Translation carries the whole bank, but
    // changing width keeps the overlap in world coordinates, even on left drags.
    function resizeBank(old,left,size) {
        if (!old) return Array(size).fill(0)
        const levels=old.levels
        if (levels.length===size) return levels
        const shift=left-old.left
        const start=Math.max(0,Math.min(levels.length,shift))
        const end=Math.max(start,Math.min(levels.length,shift+size))
        shed(old,0,start)
        shed(old,end,levels.length)
        const next=Array(size).fill(0)
        for (let k=start;k<end;k++) next[k-shift]=levels[k]
        return next
    }

    // Only the previously exposed parts can shed visible clumps. Span coordinates
    // are relative to the old edge so camera movement never cuts a deposit.
    function shed(old,first,end) {
        if (first>=end || paused) return
        const stride=Math.max(1,Math.round(5/old.zoom))
        for (const [a,b] of old.spans) {
            const limit=Math.min(end,Math.round((b-old.x)/old.zoom))
            for (let i=Math.max(first,Math.round((a-old.x)/old.zoom));i<limit;i+=stride) {
                let peak=0
                const stop=Math.min(limit,i+stride)
                for (let k=i;k<stop;k++) peak=Math.max(peak,old.levels[k])
                if (peak<.1) continue
                const w=(stop-i)*old.zoom
                clump.createObject(sky,{startX:old.x+i*old.zoom,startY:old.y-peak,
                    width:w,height:peak+1})
            }
        }
    }

    Component {
        id: clump
        Rectangle {
            id: chunk
            required property real startX
            required property real startY
            x: startX
            y: startY
            readonly property int lifetime: 920+Math.random()*560
            color: "#eff8ff"
            radius: Math.min(width,height)*.45
            antialiasing: true
            ParallelAnimation {
                running: true
                NumberAnimation { target: chunk; property: "y"; to: chunk.startY+330+Math.random()*200; duration: chunk.lifetime; easing.type: Easing.InQuad }
                NumberAnimation { target: chunk; property: "x"; to: chunk.startX+Math.random()*70-35; duration: chunk.lifetime }
                NumberAnimation { target: chunk; property: "rotation"; to: Math.random()*360-180; duration: chunk.lifetime }
                NumberAnimation { target: chunk; property: "opacity"; from: 1; to: 0; duration: chunk.lifetime; easing.type: Easing.InCubic }
                onFinished: chunk.destroy()
            }
        }
    }

    function rebuild() {
        const m=monitor
        if (!m || paused) { ledges=[]; return }
        const [cx,cy,z]=m.camera
        const windows=clients.map(c=>{
            const [x,y,w,h]=c.geometry
            return {id:String(c.id),x:(x-cx)*z-m.x,y:Math.round((y-cy)*z-m.y),
                w:w*z,h:h*z,left:x,width:w,order:(c.floating?0:100000)+(c.stack??(c.focused?0:1))}
        })
        const out=[], next={}
        for (const w of windows) {
            const inset=Math.min(22,Math.floor(w.width/4))
            const left=w.left+inset, size=w.width-2*inset
            const x=w.x+inset*z
            const old=deposits[w.id]
            const levels=resizeBank(old,left,size)
            let spans=[]
            if (w.y>=1 && w.y<=height && w.w>=12) {
                spans=[[Math.max(0,x),Math.min(width,x+size*z)]]
                for (const front of windows) {
                    if (front.order>=w.order || front.y>w.y || front.y+front.h<w.y-8) continue
                    const pieces=[]
                    for (const [a,b] of spans) {
                        if (front.x>a) pieces.push([a,Math.min(b,front.x)])
                        if (front.x+front.w<b) pieces.push([Math.max(a,front.x+front.w),b])
                    }
                    spans=pieces
                }
            }
            const readyAt=old?.readyAt ?? Date.now()+320
            next[w.id]={left,x,y:w.y,zoom:z,levels,spans,readyAt}
            for (const [a,b] of spans) if (b-a>=5)
                out.push({x:a,y:w.y,w:b-a,levels,step:z,offset:a-x,readyAt})
        }
        deposits=next
        ledges=out
    }
    property var previous: null
    property double lastSweep: 0
    onPointerChanged: {
        if (pointer && previous && pointer[0]===previous[0] && pointer[1]===previous[1]) return
        const now=Date.now()
        if (pointer && !paused) {
            const start=previous && now-lastSweep<150 ? previous : pointer
            for (let i=0;i<banks.count;i++) banks.itemAt(i)?.sweep(start,pointer)
        }
        previous=pointer
        lastSweep=now
    }

    // One thin texture per visible edge. Keep its height map through unrelated IPC updates.
    Repeater {
        id: banks
        model: sky.ledges.length
        Canvas {
            id: bank
            required property int index
            readonly property var edge: sky.ledges[index] ?? {x:0,y:0,w:0,levels:[],step:0,offset:0}
            x: edge.x
            y: edge.y-11
            width: edge.w
            height: 13
            readonly property var levels: edge.levels
            readonly property real step: edge.step
            readonly property real offset: edge.offset
            onLevelsChanged: requestPaint()
            onStepChanged: requestPaint()
            onOffsetChanged: requestPaint()
            onWidthChanged: requestPaint()
            function land(px,oldY,newY) {
                if (!step || px<x || px>=x+width || Date.now()<edge.readyAt) return false
                const k=Math.floor((offset+px-x)/step)
                const top=edge.y-levels[k]
                // Some flakes pass in front of the window. Avoid recycling
                // every flake at the very top of a maximized tile.
                if (oldY>top || newY<top || Math.random()>.72) return false
                const cap=Math.min(6+1.6*Math.sin(k*.0325)+1.2*Math.cos(k*.0725),edge.y+1)
                const amount=1.7+Math.random()
                for (let i=Math.max(0,k-16);i<=Math.min(levels.length-1,k+16);i++) {
                    if ((i+1)*step<=offset || i*step>=offset+width) continue
                    const d=(i-k)/8.4
                    levels[i]=Math.max(levels[i],Math.min(cap,levels[i]+amount*Math.exp(-d*d)))
                }
                requestPaint()
                return true
            }
            function sweep(a,b) {
                const r=23
                if (!step) return
                if (Math.min(a[1],b[1])>edge.y+r || Math.max(a[1],b[1])<edge.y-10-r) return
                const dx=b[0]-a[0], dy=b[1]-a[1]
                const len=dx*dx+dy*dy
                let dirty=false
                const first=Math.max(0,Math.floor((offset+Math.min(a[0],b[0])-r-x)/step))
                const end=Math.min(levels.length,Math.ceil((offset+Math.max(a[0],b[0])+r-x)/step))
                for (let k=first;k<end;k++) {
                    if (!levels[k]) continue
                    const center=(k+.5)*step-offset
                    if (center<0 || center>=width) continue
                    const rx=x+center-a[0], ry=edge.y-levels[k]/2-a[1]
                    const u=len ? Math.max(0,Math.min(1,(rx*dx+ry*dy)/len)) : 0
                    if ((rx-u*dx)**2+(ry-u*dy)**2<r*r) {
                        levels[k]=0
                        dirty=true
                    }
                }
                if (dirty) requestPaint()
            }
            onPaint: {
                const ctx=getContext("2d")
                ctx.clearRect(0,0,width,height)
                if (!step) return
                const grad=ctx.createLinearGradient(0,2,0,13)
                grad.addColorStop(0,"#ffffff")
                grad.addColorStop(.72,"#ebf6ff")
                grad.addColorStop(1,"#a9c8ed")
                ctx.fillStyle=grad
                ctx.beginPath()
                const first=Math.max(0,Math.floor(offset/step)-1)
                const end=Math.min(levels.length,Math.ceil((offset+width)/step))
                ctx.moveTo(first*step-offset,12)
                for (let i=first;i<end;i++) {
                    const h=levels[i] ? levels[i]+1 : 0
                    ctx.lineTo((i+.5)*step-offset,12-h)
                }
                ctx.lineTo(end*step-offset,12)
                ctx.closePath()
                ctx.fill()
            }
        }
    }

    Timer {
        interval: 32
        running: sky.visible && sky.density>0 && !sky.paused
        repeat: true
        onRunningChanged: sky.last = Date.now()
        onTriggered: {
            const now = Date.now()
            const dt = Math.min(75, now-sky.last)/1000
            sky.last = now
            for (let i=0; i<flakes.count; ++i) flakes.itemAt(i)?.fall(dt)
        }
    }
    Repeater {
        id: flakes
        model: Math.min(360, Math.round(sky.width*sky.height*sky.density/24500))
        Rectangle {
            id: flake
            readonly property real depth: Math.pow(Math.random(),1.5)
            property real phase: Math.random()*6.28
            property real start: Math.random()
            width: 1.4+3.1*depth
            height: width
            radius: width/2
            antialiasing: true
            color: depth>0.6 ? "#ffffff" : "#dfedff"
            opacity: (0.23+depth*0.49)
            Component.onCompleted: {
                x=start*sky.width
                y=Math.random()*sky.height
            }
            function fall(dt) {
                phase+=dt*(0.6+depth*.45)
                x+=(Math.sin(phase)*(8+depth*14)+3)*dt
                if (x>sky.width) x=-width
                if (x < -width) x=sky.width
                const next=y+(23+depth*53)*dt
                for (let i=0;i<banks.count;i++) {
                    if (banks.itemAt(i)?.land(x+width/2,y+height,next+height)) {
                        reset()
                        return
                    }
                }
                y=next
                if (y>sky.height) reset()
            }
            function reset() {
                x=Math.random()*sky.width
                y=-height-Math.random()*22
            }
        }
    }
}
