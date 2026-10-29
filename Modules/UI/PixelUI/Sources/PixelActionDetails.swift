import Foundation

extension PixelActionSymbols {
    static let aliases: [String:String] = [
        "arrow.backward":"arrow.left","arrow.up.forward":"arrow.up.right",
        "arrow.clockwise":"rotate.right","arrow.counterclockwise":"rotate.left",
        "arrow.trianglehead.2.clockwise":"arrow.triangle.2.circlepath","repeat":"arrow.triangle.2.circlepath",
        "play":"play.fill","stop":"stop.fill","arrowtriangle.right.fill":"play.fill",
        "arrow.up.doc":"square.and.arrow.up","square.and.arrow.down.on.square":"square.and.arrow.down",
        "arrow.up.left.and.arrow.down.right.square":"arrow.up.left.and.arrow.down.right",
        "cube.fill":"cube","square.stack.3d.up.fill":"square.stack.3d.up",
        "location.fill":"location","person.fill":"person","pawprint.fill":"pawprint",
        "shield.fill":"shield","pin":"pin.fill"
    ]

    static let details: [String:[UInt16]] = {
        var result: [String:[UInt16]] = [:]
        func add(_ name: String,_ draw: (inout PixelDrawing) -> Void) {
            var image = PixelDrawing();draw(&image);result[name] = image.rows
        }
        add("arrow.right") { $0.arrow(2,8,14,8) }
        add("arrow.up") { $0.arrow(8,14,8,2) }
        add("arrow.down") { $0.arrow(8,2,8,14) }
        add("arrow.up.right") { $0.arrow(3,12,12,3) }
        add("arrow.left.and.right") { $0.arrow(8,8,1,8);$0.arrow(8,8,14,8) }
        add("arrow.up.and.down") { $0.arrow(8,8,8,1);$0.arrow(8,8,8,14) }
        add("arrow.up.to.line") { $0.line(2,1,13,1);$0.arrow(8,14,8,4) }
        add("arrow.down.to.line") { $0.line(2,14,13,14);$0.arrow(8,1,8,11) }
        add("arrow.up.circle") { $0.ring();$0.arrow(8,12,8,4,head: 2) }
        add("arrow.triangle.branch") { $0.arrow(7,14,7,2);$0.line(7,10,12,5);$0.line(8,5,12,5);$0.line(12,5,12,9) }
        add("arrow.turn.down.right") { $0.line(3,2,3,9);$0.line(3,9,12,9);$0.arrow(9,9,13,9,head: 3) }
        add("arrow.up.left.and.arrow.down.right") { $0.arrow(7,7,2,2);$0.arrow(9,9,14,14) }
        add("arrow.down.right.and.arrow.up.left") { $0.arrow(1,1,6,6);$0.arrow(14,14,9,9) }
        add("arrow.up.right.square") { $0.box(1,5,11,14);$0.erase(7,5,11,7);$0.arrow(6,10,14,2) }
        add("rotate.right") { $0.polyline([(6,14),(3,12),(1,9),(1,5),(4,2),(9,1),(12,3),(13,5)]);$0.arrow(13,4,13,8,head: 2) }
        result["rotate.left"] = mirror(result["rotate.right"]!)
        add("arrow.triangle.2.circlepath") { $0.line(2,6,5,3);$0.line(5,3,13,3);$0.arrow(10,3,13,3,head: 2);$0.line(13,10,10,13);$0.line(10,13,2,13);$0.arrow(5,13,2,13,head: 2) }
        add("clock.arrow.circlepath") { $0.ring();$0.line(8,4,8,8);$0.line(8,8,11,8);$0.erase(1,1,6,5);$0.arrow(6,2,2,5,head: 2) }
        add("chevron.down") { $0.line(3,5,8,10);$0.line(8,10,13,5) }
        add("equal") { $0.fill(2,5,13,6);$0.fill(2,10,13,11) }
        add("circle") { $0.ring() }
        add("circle.fill") { $0.fill(5,2,10,13);$0.fill(2,5,13,10);$0.fill(3,3,12,12) }
        add("stop.fill") { $0.fill(3,3,12,12) }
        add("square") { $0.box(2,2,13,13) }
        add("square.dashed") { $0.line(2,2,5,2);$0.line(10,2,13,2);$0.line(2,13,5,13);$0.line(10,13,13,13);$0.line(2,2,2,5);$0.line(2,10,2,13);$0.line(13,2,13,5);$0.line(13,10,13,13) }
        add("plus.square") { $0.box(1,1,14,14);$0.line(8,4,8,11);$0.line(4,8,11,8) }
        add("square.grid.2x2") { for y in [2,9] { for x in [2,9] { $0.box(x,y,x+4,y+4) } } }
        add("square.grid.3x3") { for y in [1,6,11] { for x in [1,6,11] { $0.box(x,y,x+3,y+3) } } }
        add("grid") { for n in [2,6,10,14] { $0.line(2,n,14,n);$0.line(n,2,n,14) } }
        add("rectangle.on.rectangle") { $0.box(1,1,10,10);$0.erase(5,5,10,10);$0.box(5,5,14,14) }
        add("sidebar.left") { $0.box(1,2,14,13);$0.line(5,2,5,13);$0.line(2,5,3,5);$0.line(2,8,3,8);$0.line(2,11,3,11) }
        add("list.bullet") { for y in [3,7,11] { $0.fill(1,y,2,y+1);$0.fill(5,y,14,y+1) } }
        add("line.3.horizontal.decrease") { $0.fill(1,3,14,4);$0.fill(4,7,11,8);$0.fill(6,11,9,12) }
        add("cube") { $0.polyline([(1,4),(8,1),(14,4),(14,11),(8,14),(1,11),(1,4),(8,7),(14,4)]);$0.line(8,7,8,14) }
        add("square.3.layers.3d") { for y in [3,7,11] { $0.polyline([(1,y),(8,y-2),(14,y),(8,y+2),(1,y)]) } }
        add("square.stack.3d.up") { $0.box(1,6,10,14);$0.polyline([(4,5),(4,3),(12,3),(12,11)]);$0.polyline([(7,2),(7,1),(14,1),(14,8)]) }
        add("folder") { $0.polyline([(1,4),(1,2),(6,2),(8,4),(14,4),(14,13),(1,13),(1,4)]);$0.line(2,6,13,6) }
        add("archivebox") { $0.box(2,5,13,14);$0.box(1,2,14,5);$0.box(6,8,9,9) }
        add("house") { $0.polyline([(1,7),(8,1),(14,7),(12,7),(12,14),(3,14),(3,7),(1,7)]);$0.box(6,9,9,14) }
        add("building.2") { $0.box(1,7,6,14);$0.box(9,2,14,14);$0.fill(3,9,4,10);$0.fill(11,4,12,5);$0.fill(11,8,12,9);$0.line(3,13,4,13);$0.line(11,12,12,12) }
        add("doc.badge.plus") { $0.document();$0.erase(8,8,15,15);$0.line(12,8,12,14);$0.line(9,11,15,11) }
        add("doc.badge.gearshape") { $0.document();$0.erase(7,7,15,15);$0.box(9,9,13,13);$0.line(11,7,11,15);$0.line(7,11,15,11);$0.erase(11,11,11,11) }
        add("square.and.pencil") { $0.box(1,5,10,14);$0.erase(6,4,11,10);$0.polyline([(6,9),(11,2),(14,5),(7,12),(5,13),(6,9)]) }
        add("pencil") { $0.polyline([(2,11),(10,1),(14,5),(5,14),(1,15),(2,11)]);$0.line(8,4,11,7);$0.line(3,10,6,13) }
        add("square.and.arrow.up") { $0.box(2,7,13,14);$0.erase(6,6,10,9);$0.arrow(8,11,8,1,head: 3) }
        add("square.and.arrow.down") { $0.box(2,7,13,14);$0.erase(6,6,10,9);$0.arrow(8,1,8,11,head: 3) }
        add("tray.and.arrow.down") { $0.polyline([(2,9),(1,14),(14,14),(13,9)]);$0.arrow(8,1,8,10,head: 3) }
        add("shippingbox.and.arrow.backward") { $0.box(5,2,14,12);$0.line(5,5,14,5);$0.line(10,2,10,5);$0.erase(1,8,10,15);$0.arrow(10,11,1,11,head: 3) }
        add("crop") { $0.polyline([(4,1),(4,11),(14,11)]);$0.polyline([(1,4),(11,4),(11,14)]) }
        add("selection.pin.in.out") { $0.box(1,1,14,14);$0.erase(5,0,10,3);$0.erase(5,12,10,15);$0.arrow(8,1,8,6,head: 2);$0.arrow(8,14,8,9,head: 2) }
        add("viewfinder") { $0.corners();$0.fill(7,7,8,8) }
        add("scope") { $0.ring();$0.line(8,0,8,5);$0.line(8,10,8,15);$0.line(0,8,5,8);$0.line(10,8,15,8) }
        add("cursorarrow.motionlines") { $0.polyline([(3,1),(3,12),(6,9),(9,14),(11,13),(8,8),(12,8),(3,1)]);$0.line(0,3,1,3);$0.line(0,6,1,6);$0.line(0,9,1,9) }
        add("camera") { $0.box(1,4,14,13);$0.polyline([(4,4),(5,2),(10,2),(11,4)]);$0.box(6,6,10,10);$0.fill(2,6,3,7) }
        add("eyedropper") { $0.polyline([(3,10),(9,4),(12,7),(6,13),(2,14),(3,10)]);$0.line(8,2,14,8);$0.fill(11,1,13,3) }
        add("plus.magnifyingglass") { $0.glass();$0.line(6,3,6,9);$0.line(3,6,9,6) }
        add("minus.magnifyingglass") { $0.glass();$0.line(3,6,9,6) }
        add("arrow.up.left.and.down.right.magnifyingglass") { $0.glass();$0.polyline([(3,6),(3,3),(6,3)]);$0.polyline([(6,9),(9,9),(9,6)]) }
        add("questionmark.circle") { $0.ring();$0.question() }
        add("questionmark.square") { $0.box(1,1,14,14);$0.question() }
        add("questionmark.square.dashed") { $0.corners();$0.question() }
        add("info.circle") { $0.ring();$0.fill(7,3,8,4);$0.fill(7,7,8,11);$0.line(5,12,10,12) }
        add("checkmark.circle") { $0.ring();$0.polyline([(4,8),(7,11),(12,5)]) }
        add("exclamationmark.triangle") { $0.polyline([(8,1),(15,14),(1,14),(8,1)]);$0.fill(7,6,8,9);$0.fill(7,11,8,12) }
        add("exclamationmark.triangle.fill") { for y in 1...14 { let radius = (y-1)/2;$0.line(8-radius,y,min(15,8+radius),y) };$0.erase(7,6,8,9);$0.erase(7,11,8,12) }
        add("chart.bar") { $0.box(1,9,4,14);$0.box(6,5,9,14);$0.box(11,1,14,14) }
        add("waveform.path") { $0.polyline([(1,8),(4,8),(6,2),(9,14),(11,7),(14,7)]) }
        add("water.waves") { for y in [3,8,13] { $0.polyline([(1,y),(3,y-1),(5,y+1),(7,y-1),(9,y+1),(11,y-1),(14,y)]) } }
        add("leaf") { $0.polyline([(2,12),(2,6),(5,3),(14,1),(13,10),(10,13),(4,13),(2,12)]);$0.line(1,15,11,5);$0.line(7,9,7,5);$0.line(7,9,11,9) }
        add("carrot") { $0.polyline([(2,14),(4,5),(7,3),(11,7),(9,10),(2,14)]);$0.line(9,4,11,1);$0.line(10,5,14,3);$0.line(5,6,7,8);$0.line(4,10,5,11) }
        add("sparkles") { $0.polyline([(7,2),(9,6),(13,8),(9,10),(7,14),(5,10),(1,8),(5,6),(7,2)]);$0.line(13,0,13,4);$0.line(11,2,15,2) }
        add("wand.and.stars") { $0.polyline([(1,13),(10,4),(12,6),(3,15),(1,13)]);$0.line(8,6,10,8);$0.line(12,0,12,3);$0.line(10,1,14,1);$0.line(14,8,14,11);$0.line(12,9,15,9) }
        add("moon.stars") { $0.polyline([(8,1),(4,2),(1,6),(1,10),(5,14),(10,14),(13,12),(8,12),(5,9),(5,5),(8,1)]);$0.line(12,2,12,6);$0.line(10,4,14,4) }
        add("moon") { $0.polyline([(8,1),(4,2),(1,6),(1,10),(5,14),(10,14),(13,12),(8,12),(5,9),(5,5),(8,1)]) }
        for (name,rising) in [("sunrise",true),("sunset",false)] {
            add(name) {
                $0.polyline([(3,10),(3,8),(5,6),(10,6),(12,8),(12,10)]);$0.line(1,11,14,11)
                $0.line(8,1,8,3);$0.line(1,5,3,6);$0.line(12,6,14,5)
                if rising { $0.arrow(8,14,8,7,head: 2) } else { $0.arrow(8,7,8,14,head: 2) }
            }
        }
        add("globe") { $0.ring();$0.box(6,2,9,13);$0.line(2,5,13,5);$0.line(2,10,13,10) }
        add("map") { $0.polyline([(1,4),(5,1),(10,4),(14,1),(14,12),(10,15),(5,12),(1,15),(1,4)]);$0.line(5,1,5,12);$0.line(10,4,10,15) }
        add("location") { $0.polyline([(1,6),(14,1),(9,14),(7,8),(1,6)]);$0.line(7,8,14,1) }
        add("location.circle") { $0.ring();$0.polyline([(4,7),(11,4),(8,11),(7,8),(4,7)]) }
        add("pin.fill") { $0.fill(7,1,12,3);$0.polyline([(8,3),(5,7),(4,7),(3,9),(7,13),(9,12),(9,11),(13,6),(13,4)]);$0.line(5,11,1,15) }
        add("link") { $0.polyline([(6,9),(2,9),(1,8),(1,5),(4,2),(7,2),(8,3),(8,6)]);$0.polyline([(7,9),(7,12),(8,13),(11,13),(14,10),(14,7),(13,6),(10,6)]);$0.line(5,10,10,5) }
        add("point.3.connected.trianglepath.dotted") { $0.line(8,3,3,12);$0.line(8,3,13,12);$0.line(3,12,13,12);$0.box(6,1,10,5);$0.box(1,10,5,14);$0.box(11,10,15,14) }
        add("flag.checkered") { $0.line(2,1,2,14);$0.box(3,1,14,9);for y in [2,5,8] { for x in [4,7,10,13] where (x+y)%2 == 0 { $0.fill(x,y,min(14,x+1),min(9,y+1)) } } }
        add("scalemass") { $0.line(8,1,8,14);$0.line(4,14,12,14);$0.line(2,4,14,4);$0.polyline([(3,5),(1,10),(6,10),(3,5)]);$0.polyline([(12,5),(9,10),(15,10),(12,5)]) }
        add("door.left.hand.closed") { $0.box(3,1,12,14);$0.box(5,3,10,7);$0.fill(10,10,11,11) }
        add("tshirt") { $0.polyline([(1,3),(5,1),(7,4),(9,4),(11,1),(15,3),(13,7),(11,6),(11,14),(5,14),(5,6),(3,7),(1,3)]) }
        add("person") { $0.box(5,1,10,6);$0.polyline([(1,14),(2,10),(5,8),(10,8),(13,10),(14,14),(1,14)]) }
        add("person.crop.square") { $0.box(1,1,14,14);$0.box(6,3,9,6);$0.polyline([(4,12),(5,9),(10,9),(11,12)]) }
        add("person.crop.rectangle") { $0.box(1,3,14,12);$0.box(3,5,6,7);$0.line(3,10,6,10);$0.line(9,5,12,5);$0.line(9,8,12,8) }
        add("figure.stand") { $0.box(6,1,9,4);$0.line(7,5,7,10);$0.line(3,6,12,6);$0.line(7,10,4,14);$0.line(7,10,10,14) }
        add("pawprint") { $0.fill(5,8,10,13);$0.fill(3,10,12,12);$0.box(1,5,3,7);$0.box(5,1,7,4);$0.box(9,1,11,4);$0.box(13,5,15,7) }
        add("hare") { $0.box(5,1,7,7);$0.box(10,1,12,7);$0.polyline([(4,6),(2,9),(3,13),(7,15),(12,13),(14,9),(12,6)]);$0.fill(5,9,6,10);$0.fill(10,9,11,10);$0.line(7,13,9,13) }
        add("heart.fill") { $0.fill(2,3,5,4);$0.fill(10,3,13,4);$0.fill(1,5,14,8);$0.fill(3,9,12,10);$0.fill(5,11,10,12);$0.fill(7,13,8,14) }
        add("shield") { $0.polyline([(2,1),(13,1),(13,9),(11,12),(8,15),(4,12),(2,9),(2,1)]);$0.line(8,2,8,13) }
        add("bolt.shield") { $0.polyline([(2,1),(13,1),(13,9),(11,12),(8,15),(4,12),(2,9),(2,1)]);$0.polyline([(9,3),(6,8),(10,8),(7,12)]) }
        add("bolt.heart") { $0.polyline([(1,5),(3,2),(6,2),(8,4),(10,2),(13,2),(15,5),(14,9),(8,15),(2,9),(1,5)]);$0.polyline([(9,5),(6,9),(10,9),(7,13)]) }
        add("flame.fill") { $0.polyline([(8,1),(12,6),(12,3),(15,8),(14,12),(11,14),(5,14),(1,11),(2,7),(5,3),(5,7),(8,1)]);$0.polyline([(8,7),(5,12),(10,12),(8,7)]) }
        add("snow") { $0.line(8,1,8,14);$0.line(2,4,13,11);$0.line(2,11,13,4);$0.polyline([(5,2),(8,4),(11,2)]);$0.polyline([(5,13),(8,11),(11,13)]);$0.line(1,7,4,7);$0.line(11,8,14,8) }
        add("speaker.slash.fill") { $0.polyline([(1,6),(4,6),(8,2),(8,13),(4,9),(1,9),(1,6)]);$0.line(10,5,14,11);$0.line(14,5,10,11) }
        return result
    }()

    private static func mirror(_ rows: [UInt16]) -> [UInt16] {
        rows.map { row in (0..<16).reduce(UInt16(0)) { $0 | ((row >> $1)&1) << (15-$1) } }
    }
}

private struct PixelDrawing {
    var rows = [UInt16](repeating: 0,count: 16)
    mutating func fill(_ x0: Int,_ y0: Int,_ x1: Int,_ y1: Int) {
        for y in max(0,y0)...min(15,y1) { for x in max(0,x0)...min(15,x1) { rows[y] |= 1 << x } }
    }
    mutating func erase(_ x0: Int,_ y0: Int,_ x1: Int,_ y1: Int) {
        for y in max(0,y0)...min(15,y1) { for x in max(0,x0)...min(15,x1) { rows[y] &= ~(1 << x) } }
    }
    mutating func line(_ x0: Int,_ y0: Int,_ x1: Int,_ y1: Int) {
        var x = x0,y = y0
        let dx = abs(x1-x0),dy = -abs(y1-y0),sx = x0 < x1 ? 1 : -1,sy = y0 < y1 ? 1 : -1
        var error = dx+dy
        while true {
            if (0..<16).contains(x),(0..<16).contains(y) { rows[y] |= 1 << x }
            if x == x1,y == y1 { break }
            let twice = error*2
            if twice >= dy { error += dy;x += sx }
            if twice <= dx { error += dx;y += sy }
        }
    }
    mutating func arrow(_ x0: Int,_ y0: Int,_ x1: Int,_ y1: Int,head: Int = 4) {
        line(x0,y0,x1,y1)
        let dx = (x1-x0).signum(),dy = (y1-y0).signum()
        if dx != 0,dy != 0 { line(x1,y1,x1-dx*head,y1);line(x1,y1,x1,y1-dy*head) }
        else { line(x1,y1,x1-dx*head+dy*head,y1-dy*head-dx*head);line(x1,y1,x1-dx*head-dy*head,y1-dy*head+dx*head) }
    }
    mutating func polyline(_ points: [(Int,Int)]) {
        for (a,b) in zip(points,points.dropFirst()) { line(a.0,a.1,b.0,b.1) }
    }
    mutating func box(_ x0: Int,_ y0: Int,_ x1: Int,_ y1: Int) {
        line(x0,y0,x1,y0);line(x1,y0,x1,y1);line(x1,y1,x0,y1);line(x0,y1,x0,y0)
    }
    mutating func ring() { polyline([(5,1),(10,1),(14,5),(14,10),(10,14),(5,14),(1,10),(1,5),(5,1)]) }
    mutating func corners() {
        for x in [1,14] { for y in [1,14] { line(x,y,x+(x == 1 ? 3 : -3),y);line(x,y,x,y+(y == 1 ? 3 : -3)) } }
    }
    mutating func question() { polyline([(5,5),(5,3),(10,3),(11,4),(11,6),(8,8),(8,9)]);fill(7,11,8,12) }
    mutating func document() { polyline([(2,1),(9,1),(13,5),(13,14),(2,14),(2,1)]);polyline([(9,1),(9,5),(13,5)]);line(4,8,10,8);line(4,11,8,11) }
    mutating func glass() { polyline([(4,1),(8,1),(11,4),(11,8),(8,11),(4,11),(1,8),(1,4),(4,1)]);line(10,10,15,15);line(10,11,14,15) }
}
