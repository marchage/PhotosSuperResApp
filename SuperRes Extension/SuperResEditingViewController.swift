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
    
    private lazy var progressIndicator: NSProgressIndicator = {
        let indicator = NSProgressIndicator()
        indicator.style = .spinning
        indicator.isHidden = true
        indicator.controlSize = .regular
        return indicator
    }()
    
    private lazy var statusLabel: NSTextField = {
        let label = NSTextField(labelWithString: "Ready")
        label.isEditable = false
        label.isBordered = false
        label.backgroundColor = .clear
        label.alignment = .center
        label.font = .systemFont(ofSize: 12)
        return label
    }()

    override init(nibName nibNameOrNil: NSNib.Name?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nil, bundle: nil)
        print("🎬 SuperResEditingViewController init")
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        print("🎬 SuperResEditingViewController init from coder")
    }

    override func loadView() {
        print("📦 loadView called")
        self.view = NSView()
        buildLayout()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        print("✅ viewDidLoad called")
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
        stack.addArrangedSubview(progressIndicator)
        stack.addArrangedSubview(statusLabel)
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
        print("🚀 finishContentEditing called")
        
        guard let input = input, let ci = ciInput else {
            print("❌ No input or ciInput")
            completionHandler(nil)
            return
        }
        
        print("✅ Starting processing, showing UI")
        // Show processing UI immediately on main thread
        setProcessing(true, status: "Processing SuperRes...")
        
        // Do the heavy lifting on background thread
        DispatchQueue.global(qos: .userInitiated).async {
            print("🔧 Background processing started")
            var config = self.selectedPreset.config
            let recommended = SuperRes.recommendedScale(for: ci.extent, desiredScale: config.scale, maxOutputDimension: self.maxDimension)
            config.scale = recommended
            config.maxOutputDimension = self.maxDimension
            
            DispatchQueue.main.async {
                print("📊 Upscaling...")
                self.statusLabel.stringValue = "Upscaling image..."
                self.statusLabel.isHidden = false
            }
            
            let outCI = self.processor.upscale(ciImage: ci, config: config)
            let output = PHContentEditingOutput(contentEditingInput: input)

            DispatchQueue.main.async {
                print("🎨 Rendering...")
                self.statusLabel.stringValue = "Rendering output..."
            }
            
            let ctx = CIContext()
            guard let cg = ctx.createCGImage(outCI, from: outCI.extent) else {
                print("❌ Failed to create CGImage")
                DispatchQueue.main.async {
                    self.setProcessing(false, status: "Failed to render image")
                }
                completionHandler(nil)
                return
            }

            // Persist result with source metadata
            do {
                DispatchQueue.main.async {
                    print("💾 Writing file...")
                    self.statusLabel.stringValue = "Writing file..."
                }
                
                try ImageWriter.write(cg, to: output.renderedContentURL, sourceURL: input.fullSizeImageURL)
                let adjustmentPayload: [String: String] = ["preset": "crisp", "scale": "\(config.scale)"]
                output.adjustmentData = PHAdjustmentData(
                    formatIdentifier: "com.example.superres",
                    formatVersion: "1.0",
                    data: try JSONEncoder().encode(adjustmentPayload)
                )
                
                print("✅ Processing complete!")
                DispatchQueue.main.async {
                    self.setProcessing(false, status: "✓ Complete!")
                }
                
                completionHandler(output)
            } catch {
                print("❌ Error: \(error)")
                DispatchQueue.main.async {
                    self.setProcessing(false, status: "Error: \(error.localizedDescription)")
                }
                completionHandler(nil)
            }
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
    
    private func setProcessing(_ isProcessing: Bool, status: String) {
        progressIndicator.isHidden = !isProcessing
        statusLabel.isHidden = false
        statusLabel.stringValue = status
        
        if isProcessing {
            progressIndicator.startAnimation(nil)
        } else {
            progressIndicator.stopAnimation(nil)
            // Hide status after a delay if successful
            if status.contains("✓") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                    self.statusLabel.isHidden = true
                }
            }
        }
        
        // Disable controls during processing
        presetPopup.isEnabled = !isProcessing
        dimensionField.isEnabled = !isProcessing
        applyButton.isEnabled = !isProcessing
    }
}
