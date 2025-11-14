import AppKit
import Photos
import PhotosUI
import CoreImage
import SuperResCore

// Modern, full-bleed editor with zoom + presets
final class SuperResEditingViewController: NSViewController, PHContentEditingController {
    private var input: PHContentEditingInput?
    private let processor = SuperResProcessor()
    private var ciInput: CIImage?
    private var previewCI: CIImage?
    private var originalCompareImage: NSImage?

    // UI State
    private var selectedPreset: SuperResQualityPreset = .balanced { didSet { schedulePreview() } }
    private var selectedScale: CGFloat = 2.0 { didSet { schedulePreview() } }
    private var maxDimension: CGFloat = 4096 { didSet { /* final export only */ } }
    private var useBicubic: Bool = false { didSet { schedulePreview() } }
    private var previewMax: CGFloat = 1400 { didSet { schedulePreview() } }
    private var previewDebounceWork: DispatchWorkItem?
    private var compareEnabled: Bool = false { didSet { updateCompareVisibility() } }
    private var compareFraction: CGFloat = 0.5 { didSet { updateCompareMask(); updateCompareHandlePosition() } }

    // Persistence
    private let defaults = UserDefaults.standard
    private enum PrefKey {
        static let scale = "superres.scale"
        static let quality = "superres.quality"
        static let bicubic = "superres.bicubic"
        static let compare = "superres.compare"
        static let compareFraction = "superres.compareFraction"
    }

    // Basic inputs kept for completeness (optional in HUD)
    private lazy var presetPopup: NSPopUpButton = {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: SuperResQualityPreset.allCases.map { String(describing: $0) })
        popup.target = self
        popup.action = #selector(presetChanged)
        popup.isHidden = true
        return popup
    }()

    private lazy var dimensionField: NSTextField = {
        let tf = NSTextField(string: "4096")
        tf.target = self
        tf.action = #selector(dimensionChanged)
        tf.placeholderString = "Max Dimension"
        tf.isHidden = true
        return tf
    }()

    private let previewContainer: NSView = {
        let v = NSView()
        v.wantsLayer = true
        return v
    }()

    // Draggable compare handle (vertical divider with grab pill)
    private lazy var compareHandle: NSView = {
        let h = NSView(frame: .zero)
        h.wantsLayer = true
        h.layer?.backgroundColor = NSColor.clear.cgColor
        h.isHidden = true
        h.translatesAutoresizingMaskIntoConstraints = false

        // Visible thin line
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.9).cgColor
        line.translatesAutoresizingMaskIntoConstraints = false
        h.addSubview(line)

        // Small grab pill in the middle
        let grab = NSView()
        grab.wantsLayer = true
        grab.layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.95).cgColor
        grab.layer?.cornerRadius = 6
        grab.translatesAutoresizingMaskIntoConstraints = false
        h.addSubview(grab)

        NSLayoutConstraint.activate([
            h.widthAnchor.constraint(equalToConstant: 24),

            line.centerXAnchor.constraint(equalTo: h.centerXAnchor),
            line.topAnchor.constraint(equalTo: h.topAnchor),
            line.bottomAnchor.constraint(equalTo: h.bottomAnchor),
            line.widthAnchor.constraint(equalToConstant: 2),

            grab.centerXAnchor.constraint(equalTo: h.centerXAnchor),
            grab.centerYAnchor.constraint(equalTo: h.centerYAnchor),
            grab.widthAnchor.constraint(equalToConstant: 12),
            grab.heightAnchor.constraint(equalToConstant: 24)
        ])

        let pan = NSPanGestureRecognizer(target: self, action: #selector(handleDragged(_:)))
        h.addGestureRecognizer(pan)
        return h
    }()

    private lazy var processedImageView: NSImageView = {
        let iv = NSImageView(frame: .zero)
        iv.imageAlignment = .alignCenter
        iv.imageScaling = .scaleNone
        iv.wantsLayer = true
        iv.layer?.backgroundColor = NSColor.clear.cgColor
        return iv
    }()

    private lazy var originalImageView: NSImageView = {
        let iv = NSImageView(frame: .zero)
        iv.imageAlignment = .alignCenter
        iv.imageScaling = .scaleNone
        iv.wantsLayer = true
        iv.isHidden = true
        return iv
    }()

    private lazy var previewScrollView: NSScrollView = {
        let sv = NSScrollView()
        sv.translatesAutoresizingMaskIntoConstraints = false
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = true
        sv.borderType = .noBorder
        sv.drawsBackground = true
        sv.backgroundColor = NSColor.windowBackgroundColor
        sv.documentView = previewContainer
        sv.allowsMagnification = true
        sv.minMagnification = 0.25
        sv.maxMagnification = 6.0
        sv.magnification = 1.0
        return sv
    }()

    private lazy var applyButton: NSButton = {
        let btn = NSButton(title: "Apply", target: self, action: #selector(applyEdits))
        btn.bezelStyle = .rounded
        return btn
    }()

    private lazy var bicubicToggle: NSButton = {
        let btn = NSButton(checkboxWithTitle: "Bicubic", target: self, action: #selector(bicubicChanged))
        btn.setButtonType(.switch)
        btn.state = .off
        return btn
    }()

    private lazy var compareToggle: NSButton = {
        let btn = NSButton(checkboxWithTitle: "Compare", target: self, action: #selector(compareToggled))
        btn.setButtonType(.switch)
        btn.state = .off
        return btn
    }()

    private lazy var compareSlider: NSSlider = {
        let sl = NSSlider(value: Double(compareFraction), minValue: 0.0, maxValue: 1.0, target: self, action: #selector(compareSliderChanged))
        sl.isHidden = true
        sl.widthAnchor.constraint(equalToConstant: 120).isActive = true
        return sl
    }()

    private lazy var qualityControl: NSSegmentedControl = {
        let seg = NSSegmentedControl(labels: ["Fast","Balanced","Crisp"], trackingMode: .selectOne, target: self, action: #selector(qualityChanged))
        seg.selectedSegment = 1
        return seg
    }()

    private lazy var scaleControl: NSSegmentedControl = {
        let seg = NSSegmentedControl(labels: ["1x","2x","4x","8x"], trackingMode: .selectOne, target: self, action: #selector(scaleChanged))
        seg.selectedSegment = 1
        return seg
    }()

    private lazy var zoomSlider: NSSlider = {
        let sl = NSSlider(value: 1.0, minValue: 0.25, maxValue: 4.0, target: self, action: #selector(zoomChanged))
        sl.allowsTickMarkValuesOnly = false
        sl.translatesAutoresizingMaskIntoConstraints = false
        sl.widthAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true
        sl.setContentHuggingPriority(.defaultLow, for: .horizontal)
        sl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return sl
    }()

    private lazy var fitButton: NSButton = {
        let b = NSButton(title: "Fit", target: self, action: #selector(fitPreview))
        b.bezelStyle = .rounded
        return b
    }()

    private lazy var oneToOneButton: NSButton = {
        let b = NSButton(title: "1:1", target: self, action: #selector(oneToOnePreview))
        b.bezelStyle = .rounded
        return b
    }()

    private lazy var activity: NSProgressIndicator = {
        let a = NSProgressIndicator()
        a.style = .spinning
        a.controlSize = .small
        a.isDisplayedWhenStopped = false
        a.translatesAutoresizingMaskIntoConstraints = false
        return a
    }()

    override func loadView() {
        self.view = NSView()
        buildLayout()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        centerContentIfNeeded()
    }

    private func buildLayout() {
        // Main preview area
        view.addSubview(previewScrollView)
        NSLayoutConstraint.activate([
            previewScrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            previewScrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            previewScrollView.topAnchor.constraint(equalTo: view.topAnchor),
        ])

        // Add image views inside container
        previewContainer.addSubview(processedImageView)
        previewContainer.addSubview(originalImageView)
        previewContainer.addSubview(compareHandle)

        // HUD-style control strip at bottom using visual effect
        let hud = NSVisualEffectView()
        hud.translatesAutoresizingMaskIntoConstraints = false
        hud.material = .hudWindow
        hud.blendingMode = .withinWindow
        hud.state = .active
        view.addSubview(hud)

        NSLayoutConstraint.activate([
            hud.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hud.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hud.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            hud.topAnchor.constraint(equalTo: previewScrollView.bottomAnchor),
            hud.heightAnchor.constraint(equalToConstant: 56)
        ])

        let hudStack = NSStackView()
        hudStack.translatesAutoresizingMaskIntoConstraints = false
        hudStack.orientation = .horizontal
        hudStack.alignment = .centerY
        hudStack.spacing = 12
        hud.addSubview(hudStack)

        NSLayoutConstraint.activate([
            hudStack.leadingAnchor.constraint(equalTo: hud.leadingAnchor, constant: 12),
            hudStack.trailingAnchor.constraint(equalTo: hud.trailingAnchor, constant: -12),
            hudStack.topAnchor.constraint(equalTo: hud.topAnchor, constant: 8),
            hudStack.bottomAnchor.constraint(equalTo: hud.bottomAnchor, constant: -8)
        ])

        // Assemble controls
        let scaleLabel = label("Scale:")
        let qualityLabel = label("Quality:")
        let zoomLabel = label("Zoom:")

        hudStack.addArrangedSubview(scaleLabel)
        hudStack.addArrangedSubview(scaleControl)
        hudStack.addArrangedSubview(qualityLabel)
        hudStack.addArrangedSubview(qualityControl)
        hudStack.addArrangedSubview(bicubicToggle)
        hudStack.addArrangedSubview(compareToggle)
        hudStack.addArrangedSubview(compareSlider)
        hudStack.addArrangedSubview(NSView()) // spacer
        hudStack.addArrangedSubview(zoomLabel)
        hudStack.addArrangedSubview(zoomSlider)
        hudStack.addArrangedSubview(fitButton)
        hudStack.addArrangedSubview(oneToOneButton)
        hudStack.addArrangedSubview(activity)
        hudStack.addArrangedSubview(applyButton)
    }

    private func label(_ text: String) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.textColor = .labelColor
        return l
    }

    // MARK: - PHContentEditingController

    func canHandle(_ adjustmentData: PHAdjustmentData) -> Bool {
        return adjustmentData.formatIdentifier == "com.example.superres" || adjustmentData.data.isEmpty
    }

    func startContentEditing(with contentEditingInput: PHContentEditingInput, placeholderImage: NSImage) {
        self.input = contentEditingInput
        if let url = contentEditingInput.fullSizeImageURL {
            let orientation = CGImagePropertyOrientation(rawValue: UInt32(contentEditingInput.fullSizeImageOrientation)) ?? .up
            self.ciInput = CIImage(contentsOf: url)?.oriented(orientation)
            loadPreferences()
            regeneratePreview()
        }
    }

    func finishContentEditing(completionHandler: @escaping (PHContentEditingOutput?) -> Void) {
        guard let input = input, let ci = ciInput else {
            completionHandler(nil); return
        }
        var config = selectedPreset.config
        config.preferBicubic = useBicubic
        let recommended = SuperRes.recommendedScale(for: ci.extent, desiredScale: config.scale, maxOutputDimension: maxDimension)
        config.scale = recommended
        config.maxOutputDimension = maxDimension
        let outCI = processor.upscale(ciImage: ci, config: config)
        let output = PHContentEditingOutput(contentEditingInput: input)

        let ctx = CIContext()
        guard let cg = ctx.createCGImage(outCI, from: outCI.extent) else { completionHandler(nil); return }

        do {
            try ImageWriter.write(cg, to: output.renderedContentURL, sourceURL: input.fullSizeImageURL)
            let adjustmentPayload: [String: String] = ["preset": "crisp", "scale": "\(config.scale)"]
            output.adjustmentData = PHAdjustmentData(
                formatIdentifier: "com.example.superres",
                formatVersion: "1.0",
                data: try JSONEncoder().encode(adjustmentPayload)
            )
            completionHandler(output)
        } catch {
            completionHandler(nil)
        }
    }

    func cancelContentEditing() { }
    var shouldShowCancelConfirmation: Bool { false }

    // MARK: - Actions
    @objc private func presetChanged() {
        let idx = presetPopup.indexOfSelectedItem
        selectedPreset = SuperResQualityPreset.allCases[idx]
    }

    @objc private func dimensionChanged() {
        let value = CGFloat(Double(dimensionField.stringValue) ?? Double(maxDimension))
        maxDimension = max(256, value)
    }

    @objc private func applyEdits() { regeneratePreview() }
    @objc private func bicubicChanged() { useBicubic = (bicubicToggle.state == .on) }
    @objc private func compareToggled() { compareEnabled = (compareToggle.state == .on); defaults.set(compareEnabled, forKey: PrefKey.compare) }
    @objc private func compareSliderChanged() { compareFraction = CGFloat(compareSlider.doubleValue); defaults.set(compareFraction, forKey: PrefKey.compareFraction) }

    @objc private func qualityChanged() {
        switch qualityControl.selectedSegment {
        case 0: selectedPreset = .fast
        case 1: selectedPreset = .balanced
        default: selectedPreset = .crisp
        }
        defaults.set(qualityControl.selectedSegment, forKey: PrefKey.quality)
    }

    @objc private func scaleChanged() {
        let map: [Int: CGFloat] = [0: 1.0, 1: 2.0, 2: 4.0, 3: 8.0]
        selectedScale = map[scaleControl.selectedSegment] ?? 2.0
        defaults.set(scaleControl.selectedSegment, forKey: PrefKey.scale)
    }

    @objc private func zoomChanged() { previewScrollView.magnification = zoomSlider.doubleValue }
    @objc private func fitPreview() {
        guard let img = processedImageView.image else { return }
        let container = previewScrollView.contentView.bounds.size
        let size = img.size
        if size.width <= 0 || size.height <= 0 { return }
        let sx = container.width / size.width
        let sy = container.height / size.height
        let scale = min(max(0.25, min(sx, sy)), 6.0)
        previewScrollView.magnification = scale
        zoomSlider.doubleValue = scale
    }
    @objc private func oneToOnePreview() { previewScrollView.magnification = 1.0; zoomSlider.doubleValue = 1.0 }

    private func schedulePreview() {
        previewDebounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.regeneratePreview() }
        previewDebounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func regeneratePreview() {
        guard let ci = ciInput else { return }
        activity.startAnimation(nil)
        DispatchQueue.global(qos: .userInitiated).async {
            var cfg = self.selectedPreset.config
            cfg.preferBicubic = self.useBicubic
            cfg.scale = SuperRes.recommendedScale(for: ci.extent, desiredScale: self.selectedScale, maxOutputDimension: self.previewMax)
            cfg.maxOutputDimension = self.previewMax
            let out = self.processor.upscale(ciImage: ci, config: cfg)
            let cg = self.processor.renderedCGImage(from: out)
            DispatchQueue.main.async {
                self.activity.stopAnimation(nil)
                if let cg = cg {
                    let rep = NSBitmapImageRep(cgImage: cg)
                    let img = NSImage(size: rep.size)
                    img.addRepresentation(rep)
                    self.processedImageView.image = img
                    self.processedImageView.frame = NSRect(origin: .zero, size: rep.size)

                    // Generate original scaled image for compare overlay
                    let origSize = rep.size
                    let origImg = NSImage(size: origSize)
                    origImg.lockFocus()
                    NSGraphicsContext.current?.imageInterpolation = .high
                    // Draw original CI into scaled rect
                    let ctxRect = NSRect(origin: .zero, size: origSize)
                    let tmpRepCtx = NSGraphicsContext.current
                    if let cgOrig = CIContext().createCGImage(ci, from: ci.extent) {
                        let base = NSImage(cgImage: cgOrig, size: NSSize(width: ci.extent.width, height: ci.extent.height))
                        base.draw(in: ctxRect, from: NSRect(origin: .zero, size: base.size), operation: .copy, fraction: 1.0)
                    }
                    tmpRepCtx?.flushGraphics()
                    origImg.unlockFocus()
                    self.originalCompareImage = origImg
                    self.originalImageView.image = origImg
                    self.originalImageView.frame = NSRect(origin: .zero, size: origSize)
                    self.previewContainer.frame = NSRect(origin: .zero, size: origSize)
                    self.updateCompareMask()
                    self.centerContentIfNeeded()
                    if self.previewScrollView.magnification == 1.0 { self.fitPreview() }
                }
            }
        }
    }

    // Center content when smaller than viewport to avoid hard left alignment (optional aesthetic)
    private func centerContentIfNeeded() {
        guard let doc = previewScrollView.documentView else { return }
        let bounds = previewScrollView.contentView.bounds.size
        var frame = doc.frame
        var originX: CGFloat = 0
        var originY: CGFloat = 0
        if frame.size.width < bounds.width { originX = (bounds.width - frame.size.width)/2 }
        if frame.size.height < bounds.height { originY = (bounds.height - frame.size.height)/2 }
        doc.setFrameOrigin(NSPoint(x: originX, y: originY))
    }

    // MARK: - Compare Support
    private func updateCompareVisibility() {
        originalImageView.isHidden = !compareEnabled
        compareSlider.isHidden = !compareEnabled
        compareHandle.isHidden = !compareEnabled
        updateCompareMask()
        updateCompareHandlePosition()
    }

    private func updateCompareMask() {
        guard compareEnabled, let img = processedImageView.image else { return }
        let width = img.size.width
        let height = img.size.height
        if originalImageView.layer?.mask == nil {
            let maskLayer = CAShapeLayer()
            originalImageView.layer?.mask = maskLayer
        }
        if let mask = originalImageView.layer?.mask as? CAShapeLayer {
            let revealWidth = max(0.0, min(width, compareFraction * width))
            let path = CGMutablePath()
            path.addRect(CGRect(x: 0, y: 0, width: revealWidth, height: height))
            mask.path = path
            mask.frame = CGRect(x: 0, y: 0, width: width, height: height)
        }
    }

    // Position the draggable handle according to current fraction
    private func updateCompareHandlePosition() {
        guard compareEnabled, let img = processedImageView.image else { return }
        let width = img.size.width
        let height = img.size.height
        let xPos = max(0.0, min(width, compareFraction * width))
        // Update frame (auto layout only sets width; we manage x/height manually)
        compareHandle.frame = NSRect(x: xPos - (compareHandle.frame.width / 2), y: 0, width: compareHandle.frame.width, height: height)
    }

    // Gesture handling for dragging compare handle
    @objc private func handleDragged(_ gr: NSPanGestureRecognizer) {
        guard compareEnabled, let img = processedImageView.image else { return }
        let loc = gr.location(in: previewContainer)
        let width = img.size.width
        let clampedX = max(0.0, min(width, loc.x))
        let frac = clampedX / width
        compareFraction = frac
        compareSlider.doubleValue = Double(frac)
        defaults.set(frac, forKey: PrefKey.compareFraction)
    }

    // MARK: - Preferences
    private func loadPreferences() {
        if let q = defaults.object(forKey: PrefKey.quality) as? Int, (0...2).contains(q) {
            qualityControl.selectedSegment = q
            switch q { case 0: selectedPreset = .fast; case 1: selectedPreset = .balanced; default: selectedPreset = .crisp }
        }
        if let s = defaults.object(forKey: PrefKey.scale) as? Int, (0...3).contains(s) {
            scaleControl.selectedSegment = s
            let map: [Int: CGFloat] = [0: 1.0, 1: 2.0, 2: 4.0, 3: 8.0]
            selectedScale = map[s] ?? 2.0
        }
        if defaults.object(forKey: PrefKey.bicubic) != nil {
            useBicubic = defaults.bool(forKey: PrefKey.bicubic)
            bicubicToggle.state = useBicubic ? .on : .off
        }
        if defaults.object(forKey: PrefKey.compare) != nil {
            compareEnabled = defaults.bool(forKey: PrefKey.compare)
            compareToggle.state = compareEnabled ? .on : .off
        }
        if let frac = defaults.object(forKey: PrefKey.compareFraction) as? Double {
            compareFraction = CGFloat(frac)
            compareSlider.doubleValue = frac
        }
    }
}
