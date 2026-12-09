import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let version = CommandLine.arguments[2]
let architecture = CommandLine.arguments.count > 3 ? CommandLine.arguments[3] : "arm64"
let appPath = CommandLine.arguments.count > 4 ? CommandLine.arguments[4] : ""
let platform = architecture == "arm64" ? "Apple Silicon" : architecture == "x86_64" ? "Intel" : architecture

let width: CGFloat = 720
let height: CGFloat = 460
let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: 1440, pixelsHigh: 920,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
)!
bitmap.size = NSSize(width: width, height: height)

let context = NSGraphicsContext(bitmapImageRep: bitmap)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context
context.imageInterpolation = .high

func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
    NSRect(x: x, y: height - y - h, width: w, height: h)
}

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
}

func text(_ value: String, x: CGFloat, y: CGFloat, w: CGFloat, size: CGFloat,
          weight: NSFont.Weight = .regular, tint: NSColor,
          alignment: NSTextAlignment = .left, monospaced: Bool = false) {
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = alignment
    let font = monospaced
        ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
        : NSFont.systemFont(ofSize: size, weight: weight)
    (value as NSString).draw(in: rect(x, y, w, size * 1.6), withAttributes: [
        .font: font,
        .foregroundColor: tint,
        .paragraphStyle: paragraph
    ])
}

// Отрисовка крупного градиентного текста в точном 2x Retina-масштабе без сжатия
func gradientText(_ value: String, x: CGFloat, y: CGFloat, size: CGFloat,
                  weight: NSFont.Weight = .semibold, colors: [NSColor]) {
    let font = NSFont.systemFont(ofSize: size, weight: weight)
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor.white
    ]
    let attrStr = NSAttributedString(string: value, attributes: attrs)
    let textSize = attrStr.size()
    let w = ceil(textSize.width)
    let h = ceil(textSize.height)
    
    let layerBitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(w) * 2,
        pixelsHigh: Int(h) * 2,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    layerBitmap.size = NSSize(width: w, height: h)
    
    let layerContext = NSGraphicsContext(bitmapImageRep: layerBitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = layerContext
    
    attrStr.draw(at: .zero)
    
    layerContext.cgContext.setBlendMode(.sourceIn)
    if let gradient = NSGradient(colors: colors) {
        gradient.draw(in: NSRect(x: 0, y: 0, width: w, height: h), angle: 0)
    }
    
    NSGraphicsContext.restoreGraphicsState()
    
    let renderedImage = NSImage(size: NSSize(width: w, height: h))
    renderedImage.addRepresentation(layerBitmap)
    renderedImage.draw(in: rect(x, y, w, h), from: .zero, operation: .sourceOver, fraction: 1.0)
}

// 1. Основной фон: плавный переход от тёмного графита к сбалансированному светло-серо-голубому
let canvas = NSRect(x: 0, y: 0, width: width, height: height)
if let bgGradient = NSGradient(colorsAndLocations:
    (color(0.15, 0.17, 0.21), 0.00),
    (color(0.28, 0.32, 0.40), 0.30),
    (color(0.70, 0.74, 0.81), 0.64),
    (color(0.87, 0.90, 0.94), 0.86),
    (color(0.92, 0.94, 0.97), 1.00)
) {
    bgGradient.draw(in: canvas, angle: 0)
}

// Мягкая светлая вуаль в нижней части
if let bottomFade = NSGradient(colorsAndLocations:
    (color(0.92, 0.94, 0.97, 0.0), 0.0),
    (color(0.90, 0.92, 0.95, 0.88), 0.72),
    (color(0.93, 0.95, 0.97, 0.96), 1.0)
) {
    bottomFade.draw(in: rect(0, 290, width, 170), angle: -90)
}

// 2. Шапка: плавный переход в тон фону
let headerRect = rect(0, 0, width, 118)
if let headerGradient = NSGradient(colorsAndLocations:
    (color(0.11, 0.13, 0.16, 0.96), 0.00),
    (color(0.19, 0.22, 0.28, 0.90), 0.36),
    (color(0.80, 0.84, 0.90, 0.86), 0.74),
    (color(0.93, 0.95, 0.97, 0.95), 1.00)
) {
    headerGradient.draw(in: headerRect, angle: 0)
}

// Разделитель шапки
if let dividerGradient = NSGradient(colorsAndLocations:
    (color(1, 1, 1, 0.14), 0.0),
    (color(0, 0, 0, 0.10), 1.0)
) {
    dividerGradient.draw(in: rect(0, 118, width, 1), angle: 0)
}

// 3. Увеличенная иконка (66x66), крупный заголовок (30 pt) и подзаголовок
let icnsFile = (appPath as NSString).appendingPathComponent("Contents/Resources/AppIcon.icns")
if let appIcon = NSImage(contentsOfFile: icnsFile) ?? Bundle(path: appPath)?.image(forResource: "AppIcon") {
    appIcon.draw(in: rect(38, 26, 66, 66), from: .zero, operation: .sourceOver, fraction: 1.0)
}

gradientText("MacInfo", x: 120, y: 28, size: 30, weight: .semibold, colors: [
    color(0.22, 0.23, 0.25), // Тёмный графит
    color(0.62, 0.63, 0.65), // Мягкий серый переход
    color(1.00, 1.00, 1.00)  // Чистый белый
])
gradientText("System Specs, Sensors & Telemetry", x: 121, y: 71, size: 12.5, weight: .regular, colors: [
    color(0.28, 0.29, 0.31), // Тёмный графит (чуть светлее заголовка для читаемости мелкого шрифта)
    color(0.66, 0.67, 0.69), // Мягкий серый переход
    color(1.00, 1.00, 1.00)  // Чистый белый
])

// 4. Индикаторные точки и бейдж версии в правой части шапки
let indicatorColors: [NSColor] = [
    color(0.16, 0.78, 0.32),
    color(0.04, 0.52, 1.00),
    color(0.96, 0.55, 0.04)
]

for (index, dotColor) in indicatorColors.enumerated() {
    let dotX = 540 + CGFloat(index) * 14
    let dotY: CGFloat = 55
    
    dotColor.withAlphaComponent(0.22).setFill()
    NSBezierPath(ovalIn: rect(dotX - 3, dotY - 3, 12, 12)).fill()
    
    dotColor.setFill()
    NSBezierPath(ovalIn: rect(dotX, dotY, 6, 6)).fill()
}

let versionBadge = NSBezierPath(roundedRect: rect(596, 44, 84, 28), xRadius: 8, yRadius: 8)
color(0.08, 0.12, 0.20, 0.08).setFill()
versionBadge.fill()
color(0.08, 0.12, 0.20, 0.16).setStroke()
versionBadge.lineWidth = 1
versionBadge.stroke()
text("v" + version, x: 596, y: 50, w: 84, size: 12, weight: .semibold,
     tint: color(0.16, 0.21, 0.30), alignment: .center, monospaced: true)

// 5 и 6. Осветлённые универсальные карточки (одинаково читаемы и белые, и чёрные подписи Finder)
for x: CGFloat in [104, 464] {
    let card = NSBezierPath(roundedRect: rect(x, 152, 152, 156), xRadius: 22, yRadius: 22)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0.06, 0.10, 0.18, 0.18)
    shadow.shadowBlurRadius = 18
    shadow.shadowOffset = NSSize(width: 0, height: -6)
    shadow.set()
    color(0.72, 0.76, 0.82, 0.80).setFill()
    card.fill()
    NSGraphicsContext.restoreGraphicsState()
    
    color(1, 1, 1, 0.45).setStroke()
    card.lineWidth = 1
    card.stroke()
}

// 7. Градиентная стрелка (тёмный графит -> белый)
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 328, y: height - 210))
arrow.line(to: NSPoint(x: 392, y: height - 210))
arrow.move(to: NSPoint(x: 380, y: height - 199))
arrow.line(to: NSPoint(x: 392, y: height - 210))
arrow.line(to: NSPoint(x: 380, y: height - 221))

if let ctx = NSGraphicsContext.current?.cgContext,
   let gradient = NSGradient(colors: [
       color(0.22, 0.23, 0.25), // Тёмный графит
       color(0.62, 0.63, 0.65), // Мягкий серый переход
       color(1.00, 1.00, 1.00)  // Чистый белый
   ]) {
    ctx.saveGState()
    
    // Превращаем линию стрелки в замкнутую фигуру для заливки градиентом
    let strokedPath = arrow.cgPath.copy(
        strokingWithWidth: 2.6,
        lineCap: .round,
        lineJoin: .round,
        miterLimit: 10
    )
    ctx.addPath(strokedPath)
    ctx.clip()
    
    // Рисуем градиент строго по длине стрелки (от x: 328 до x: 392)
    gradient.draw(
        from: NSPoint(x: 328, y: height - 210),
        to: NSPoint(x: 392, y: height - 210),
        options: []
    )
    
    ctx.restoreGState()
}


// 8. Сетка с радиальным затуханием и ЭКГ-график в стиле Activity Monitor
if let ctx = NSGraphicsContext.current?.cgContext {
    ctx.saveGState()
    
    // Область отрисовки сетки (чуть шире для мягкого затухания)
    let waveRect = rect(266, 226, 188, 88)
    
    // 1. Фоновая тёмно-серая сетка с радиальной маской затухания
    ctx.beginTransparencyLayer(in: waveRect, auxiliaryInfo: nil)
    
    let gridStep: CGFloat = 14.0
    color(0.14, 0.18, 0.25, 0.15).setStroke()
    
    let gridPath = NSBezierPath()
    gridPath.lineWidth = 0.85
    
    // Вертикальные линии сетки
    var gx = waveRect.minX + 6
    while gx < waveRect.maxX {
        gridPath.move(to: NSPoint(x: gx, y: waveRect.minY))
        gridPath.line(to: NSPoint(x: gx, y: waveRect.maxY))
        gx += gridStep
    }
    
    // Горизонтальные линии сетки
    var gy = waveRect.minY + 6
    while gy < waveRect.maxY {
        gridPath.move(to: NSPoint(x: waveRect.minX, y: gy))
        gridPath.line(to: NSPoint(x: waveRect.maxX, y: gy))
        gy += gridStep
    }
    gridPath.stroke()
    
    // Радиальная маска (вырезает сетку с плавным затуханием от центра к краям)
    ctx.setBlendMode(.destinationIn)
    let center = NSPoint(x: waveRect.midX, y: waveRect.midY)
    let radius = max(waveRect.width, waveRect.height) * 0.52
    
    if let maskGradient = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [
            color(0, 0, 0, 1.0).cgColor,  // 100% видимость в центре
            color(0, 0, 0, 0.75).cgColor, // Плавное ослабление
            color(0, 0, 0, 0.0).cgColor   // Полное растворение у краёв
        ] as CFArray,
        locations: [0.0, 0.55, 1.0]
    ) {
        ctx.drawRadialGradient(
            maskGradient,
            startCenter: center, startRadius: 0,
            endCenter: center, endRadius: radius,
            options: []
        )
    }
    
    ctx.endTransparencyLayer()
    
    // 2. Плавная кривая пульса (ЭКГ)
    let baseY = height - 275 // Базовая линия графика
    let ecgPath = NSBezierPath()
    
    // Начало слева и небольшой плавный изгиб перед пиком
    ecgPath.move(to: NSPoint(x: 288, y: baseY))
    ecgPath.curve(
        to: NSPoint(x: 314, y: baseY - 2),
        controlPoint1: NSPoint(x: 298, y: baseY - 3),
        controlPoint2: NSPoint(x: 306, y: baseY - 4)
    )
    
    // Резкий высокий пик вверх и глубокий провал вниз (QRS-комплекс)
    ecgPath.line(to: NSPoint(x: 325, y: baseY + 34))
    ecgPath.line(to: NSPoint(x: 335, y: baseY - 22))
    ecgPath.line(to: NSPoint(x: 343, y: baseY))
    
    // Плавная волна T (округлый холм)
    ecgPath.curve(
        to: NSPoint(x: 378, y: baseY),
        controlPoint1: NSPoint(x: 350, y: baseY + 15),
        controlPoint2: NSPoint(x: 368, y: baseY + 15)
    )
    
    // Малый завершающий импульс и выход к точке
    ecgPath.curve(
        to: NSPoint(x: 406, y: baseY - 1),
        controlPoint1: NSPoint(x: 386, y: baseY + 8),
        controlPoint2: NSPoint(x: 394, y: baseY - 2)
    )
    
    let endPoint = NSPoint(x: 426, y: baseY - 1)
    ecgPath.line(to: endPoint)
    
    // Мягкое мятно-зелёное свечение линии
    let glowShadow = NSShadow()
    glowShadow.shadowColor = color(0.25, 0.92, 0.58, 0.55)
    glowShadow.shadowBlurRadius = 6
    glowShadow.shadowOffset = .zero
    glowShadow.set()
    
    color(0.26, 0.88, 0.56, 0.95).setStroke()
    ecgPath.lineWidth = 2.4
    ecgPath.lineCapStyle = .round
    ecgPath.lineJoinStyle = .round
    ecgPath.stroke()
    
    // 3. Светящаяся белая точка на конце линии
    let dotShadow = NSShadow()
    dotShadow.shadowColor = color(1.0, 1.0, 1.0, 0.95)
    dotShadow.shadowBlurRadius = 8
    dotShadow.shadowOffset = .zero
    dotShadow.set()
    
    NSColor.white.setFill()
    let dotRect = NSRect(x: endPoint.x - 3.2, y: endPoint.y - 3.2, width: 6.4, height: 6.4)
    NSBezierPath(ovalIn: dotRect).fill()
    
    ctx.restoreGState()
}

// 9. Инструкции по установке
text("Drag MacInfo into Applications", x: 40, y: 332, w: 640, size: 17,
     weight: .semibold, tint: color(0.12, 0.15, 0.22), alignment: .center)
text("Перетащите MacInfo в папку «Программы»", x: 40, y: 359, w: 640, size: 12,
     tint: color(0.32, 0.37, 0.46), alignment: .center)

// 10. Футер
color(0.12, 0.16, 0.24, 0.14).setFill()
rect(40, 396, 640, 1).fill()

text("Made by opusiT", x: 40, y: 408, w: 280, size: 10.5,
     tint: color(0.30, 0.35, 0.44), alignment: .left)
text("macOS 15+  ·  " + platform, x: 400, y: 408, w: 280, size: 10.5,
     tint: color(0.30, 0.35, 0.44), alignment: .right, monospaced: true)

NSGraphicsContext.restoreGraphicsState()
try bitmap.representation(using: .tiff, properties: [:])!.write(to: output)
