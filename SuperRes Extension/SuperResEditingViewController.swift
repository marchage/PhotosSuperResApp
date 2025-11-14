import AppKit
import Photos
import PhotosUI
import CoreImage
import SuperResCore

// NOTE: Drop this file into the Photos Editing Extension target (macOS) and set the principal class accordingly.
final class SuperResEditingViewController: NSViewController, PHContentEditingController {
    private var input: PHContentEditingInput?
    private let processor = SuperResProcessor()
    private var ciInput: CIImage?
    private var previewCI: CIImage?

    // UI State
    private var selectedPreset: SuperResQualityPreset = .balanced {
        didSet { regeneratePreview() }
    }
    private var maxDimension: CGFloat = 4096 {
        didSet { regeneratePreview() }
    }

    // UI Elements
    private lazy var presetPopup: NSPopUpButton = {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: SuperResQualityPreset.allCases.map { String(describing: $0) })
        popup.target = self
        popup.action = #selector(presetChanged)
        return popup
    }()

    private lazy var dimensionField: NSTextField = {
        let tf = NSTextField(string: "4096")
        tf.target = self
        tf.action = #selector(dimensionChanged)
        tf.placeholderString = "Max Dimension"
        return tf
    }()

    private lazy var previewImageView: NSImageView = {
        let iv = NSImageView(frame: .zero)
        iv.imageAlignment = .alignCenter
        iv.imageScaling = .scaleProportionallyUpOrDown
        iv.wantsLayer = true
        iv.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        return iv
    }()

    private lazy var applyButton: NSButton = {
        let btn = NSButton(title: "Apply SuperRes", target: self, action: #selector(applyEdits))
        btn.bezelStyle = .rounded
        return btn
    }()

    override func loadView() {
        self.view = NSView()
        buildLayout()
    }

    private func buildLayout() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false

        let controls = NSStackView()
        controls.orientation = .horizontal
        controls.spacing = 8
        controls.addArrangedSubview(presetPopup)
        controls.addArrangedSubview(dimensionField)
        controls.addArrangedSubview(applyButton)

        stack.addArrangedSubview(controls)
        stack.addArrangedSubview(previewImageView)

        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -16),
            previewImageView.widthAnchor.constraint(equalTo: stack.widthAnchor),
            previewImageView.heightAnchor.constraint(equalToConstant: 300)
        ])
    }

    // MARK: - PHContentEditingController

    func canHandle(_ adjustmentData: PHAdjustmentData) -> Bool {
        // Accept our own format identifier, or proceed for new edits
        return adjustmentData.formatIdentifier == "com.example.superres" || adjustmentData.data.isEmpty
    }

    func startContentEditing(with contentEditingInput: PHContentEditingInput, placeholderImage: NSImage) {
        self.input = contentEditingInput
        if let url = contentEditingInput.fullSizeImageURL {
            // Apply Photos-provided orientation
            let orientation = CGImagePropertyOrientation(rawValue: UInt32(contentEditingInput.fullSizeImageOrientation)) ?? .up
            self.ciInput = CIImage(contentsOf: url)?.oriented(orientation)
            regeneratePreview()
        }
    }

    func finishContentEditing(completionHandler: @escaping (PHContentEditingOutput?) -> Void) {
        guard let input = input, let ci = ciInput else {
            completionHandler(nil); return
        }
        var config = selectedPreset.config
        let recommended = SuperRes.recommendedScale(for: ci.extent, desiredScale: config.scale, maxOutputDimension: maxDimension)
        config.scale = recommended
        config.maxOutputDimension = maxDimension
        let outCI = processor.upscale(ciImage: ci, config: config)
        let output = PHContentEditingOutput(contentEditingInput: input)

        let ctx = CIContext()
        guard let cg = ctx.createCGImage(outCI, from: outCI.extent) else { completionHandler(nil); return }

        // Persist result with source metadata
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
    
    func finishContentEditing(completionHandler: @escaping ((PHContentEditingOutput?) -> Void)) async {
        await withCheckedContinuation { continuation in
            finishContentEditing { output in
                completionHandler(output)
                continuation.resume()
            }
        }
    }

    // MARK: - Actions
    @objc private func presetChanged() {
        let idx = presetPopup.indexOfSelectedItem
        selectedPreset = SuperResQualityPreset.allCases[idx]
    }

    @objc private func dimensionChanged() {
        let value = CGFloat(Double(dimensionField.stringValue) ?? Double(maxDimension))
        maxDimension = max(256, value) // enforce a reasonable minimum
    }

    @objc private func applyEdits() {
        // Photos calls finishContentEditing after user confirms; here we could trigger UI state or validation.
        regeneratePreview()
    }

    private func regeneratePreview() {
        guard let ci = ciInput else { return }
        previewCI = processor.makePreview(ciImage: ci, preset: selectedPreset, targetMaxDimension: 1024)
        if let previewCI = previewCI, let cg = processor.renderedCGImage(from: previewCI) {
            let rep = NSBitmapImageRep(cgImage: cg)
            let img = NSImage(size: rep.size)
            img.addRepresentation(rep)
            previewImageView.image = img
        }
    }
}
