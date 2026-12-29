import CoreGraphics

// Shared outlines for the header and Dock. Design units run left to right,
// with y pointing down. The two counters are true cutouts in the wordmark.
enum OOFMark {
    static let bounds = CGRect(x: 52, y: 284, width: 1454, height: 499)
    static let ink = color(0x1B1E1C)
    static let orange = color(0xFA4F21)
    static let paper = CGColor(srgbRed: 0.917, green: 0.908, blue: 0.867, alpha: 1)

    private static func color(_ hex: Int) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    private static func outline(_ x: CGFloat, _ y: CGFloat, _ segments: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)]) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: x, y: y))
        for (ax, ay, bx, by, ex, ey) in segments {
            path.addCurve(to: CGPoint(x: ex, y: ey), control1: CGPoint(x: ax, y: ay), control2: CGPoint(x: bx, y: by))
        }
        path.closeSubpath()
        return path
    }

    // One silhouette keeps the two O's joined even at 16 px.
    private static let pair = outline(53, 584, [
        (53, 429, 196, 284, 359, 284),
        (466, 284, 542, 350, 550, 445),
        (600, 367, 690, 318, 779, 318),
        (885, 318, 959, 389, 959, 489),
        (959, 639, 843, 782, 701, 782),
        (596, 782, 522, 721, 510, 629),
        (458, 722, 358, 782, 258, 782),
        (136, 782, 53, 701, 53, 584)
    ])
    private static let left = outline(216, 539, [
        (216, 468, 290, 407, 361, 407),
        (413, 407, 446, 438, 446, 489),
        (446, 561, 374, 625, 305, 625),
        (250, 625, 216, 591, 216, 539)
    ])
    private static let right = outline(646, 561, [
        (646, 493, 715, 431, 787, 431),
        (838, 431, 869, 461, 869, 510),
        (869, 580, 799, 644, 733, 644),
        (680, 644, 646, 611, 646, 561)
    ])
    private static let letterF = outline(910, 712, [
        (931, 600, 956, 480, 977, 381),
        (988, 332, 1022, 316, 1079, 313),
        (1148, 310, 1201, 306, 1252, 305),
        (1300, 304, 1325, 326, 1320, 369),
        (1315, 414, 1287, 437, 1249, 438),
        (1216, 439, 1184, 440, 1152, 441),
        (1130, 442, 1127, 454, 1123, 476),
        (1154, 475, 1187, 472, 1215, 472),
        (1262, 471, 1284, 495, 1276, 539),
        (1269, 581, 1246, 604, 1206, 606),
        (1177, 607, 1153, 608, 1127, 609),
        (1110, 610, 1104, 614, 1101, 632),
        (1095, 661, 1091, 683, 1086, 705),
        (1076, 754, 1043, 767, 984, 771),
        (928, 775, 902, 757, 910, 712)
    ])
    private static let bang = outline(1302, 537, [
        (1318, 469, 1331, 411, 1347, 343),
        (1355, 307, 1373, 292, 1408, 292),
        (1428, 292, 1444, 292, 1460, 292),
        (1502, 292, 1513, 321, 1499, 357),
        (1477, 416, 1451, 486, 1423, 550),
        (1411, 578, 1396, 588, 1363, 588),
        (1320, 589, 1292, 581, 1302, 537)
    ])
    private static let beat = outline(1225, 704, [
        (1225, 654, 1273, 606, 1325, 606),
        (1371, 606, 1401, 637, 1401, 680),
        (1401, 730, 1353, 776, 1300, 776),
        (1256, 776, 1225, 748, 1225, 704)
    ])

    // The same wordmark is used in the header and the app icon.
    private static func drawPair(_ c: CGContext) {
        c.setFillColor(ink)
        c.addPath(pair)
        c.addPath(left)
        c.addPath(right)
        c.drawPath(using: .eoFill)
        c.setFillColor(orange)
        for point in [CGPoint(x: 378, y: 465), CGPoint(x: 804, y: 488)] {
            c.fillEllipse(in: CGRect(x: point.x - 40, y: point.y - 40, width: 80, height: 80))
        }
    }

    static func draw(in rect: CGRect, context c: CGContext) {
        let scale = min(rect.width / bounds.width, rect.height / bounds.height)
        c.saveGState()
        c.translateBy(x: rect.midX, y: rect.midY)
        c.scaleBy(x: scale, y: scale)
        c.translateBy(x: -bounds.midX, y: -bounds.midY)
        drawPair(c)
        c.setFillColor(ink)
        c.addPath(letterF)
        c.fillPath()
        c.setFillColor(orange)
        c.addPath(bang)
        c.addPath(beat)
        c.fillPath()
        c.restoreGState()
    }
}
