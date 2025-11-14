//
//  PhotoEditingViewController.swift
//  SuperRes Extension
//
//  Created by Marc Hage on 13/11/2025.
//

import Cocoa
import Photos
import PhotosUI
import CoreImage
import SuperResCore

// Helper extension for constraint priorities
extension NSLayoutConstraint {
    func withPriority(_ priority: NSLayoutConstraint.Priority) -> NSLayoutConstraint {
        self.priority = priority
        return self
    }
}

class PhotoEditingViewController: NSViewController, PHContentEditingController {

    var input: PHContentEditingInput?
    private let processor = SuperResProcessor()
    private var ciInput: CIImage?
    private var scaleMultiplier: CGFloat = 2 // 2x, 4x, or 8x
    
    // UI Elements - will be added programmatically
    private var progressIndicator: NSProgressIndicator!
    private var statusLabel: NSTextField!
    private var previewImageView: NSImageView!
    private var applyButton: NSButton!
    private var scale2xButton: NSButton!
    private var scale4xButton: NSButton!
    private var scale8xButton: NSButton!
    
    override var preferredContentSize: NSSize {
        get {
            // Request a large size from Photos to fill the editing area
            let size = NSSize(width: 1000, height: 800)
            print("📏 preferredContentSize getter called, returning \(size)")
            return size
        }
        set {
            print("📏 preferredContentSize setter called with: \(newValue)")
            super.preferredContentSize = newValue
            // Update view size to match what Photos is offering
            if newValue.width > 0 && newValue.height > 0 {
                view.setFrameSize(newValue)
                view.needsLayout = true
            }
        }
    }
    
    override init(nibName nibNameOrNil: NSNib.Name?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
        print("🎬 PhotoEditingViewController init(nibName:bundle:)")
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        print("🎬 PhotoEditingViewController init(coder:)")
    }
    
    override func loadView() {
        // Create the main view with autoresizing - start with a large size
        let mainView = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 800))
        mainView.autoresizingMask = [.width, .height]
        mainView.wantsLayer = true
        mainView.layer?.backgroundColor = NSColor.black.cgColor
        self.view = mainView
        print("📦 loadView called - view frame: \(mainView.frame)")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        print("🎬 viewDidLoad - view frame: \(view.frame)")
        setupProgressUI()
        
        // Set a dark background to match Photos
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor
    }
    
    override func viewWillAppear() {
        super.viewWillAppear()
        print("👁️ viewWillAppear - view frame: \(view.frame)")
        // Update preferred content size when view appears
        preferredContentSize = NSSize(width: 900, height: 700)
    }
    
    override func viewDidAppear() {
        super.viewDidAppear()
        print("✅ viewDidAppear - view frame: \(view.frame)")
        
        // Force the view to fill its container
        if let window = view.window {
            print("🪟 Window frame: \(window.frame)")
            view.frame = window.contentView?.bounds ?? view.frame
        }
    }
    
    private func setupProgressUI() {
        // Create a container for the top controls
        let controlsContainer = NSView()
        controlsContainer.translatesAutoresizingMaskIntoConstraints = false
        controlsContainer.wantsLayer = true
        view.addSubview(controlsContainer)
        
        // Set high compression resistance to prevent controls from being hidden
        controlsContainer.setContentHuggingPriority(.defaultHigh, for: .vertical)
        controlsContainer.setContentCompressionResistancePriority(.required, for: .vertical)
        
        // Add scale selector label
        let scaleLabel = NSTextField(labelWithString: "Scale:")
        scaleLabel.translatesAutoresizingMaskIntoConstraints = false
        scaleLabel.alignment = .right
        scaleLabel.font = .systemFont(ofSize: 12)
        controlsContainer.addSubview(scaleLabel)
        
        // Add segmented control instead of radio buttons
        scale2xButton = NSButton(title: "2×", target: self, action: #selector(scaleChanged))
        scale2xButton.translatesAutoresizingMaskIntoConstraints = false
        scale2xButton.bezelStyle = .rounded
        scale2xButton.setButtonType(.pushOnPushOff)
        scale2xButton.state = .on
        controlsContainer.addSubview(scale2xButton)
        
        scale4xButton = NSButton(title: "4×", target: self, action: #selector(scaleChanged))
        scale4xButton.translatesAutoresizingMaskIntoConstraints = false
        scale4xButton.bezelStyle = .rounded
        scale4xButton.setButtonType(.pushOnPushOff)
        controlsContainer.addSubview(scale4xButton)
        
        scale8xButton = NSButton(title: "8×", target: self, action: #selector(scaleChanged))
        scale8xButton.translatesAutoresizingMaskIntoConstraints = false
        scale8xButton.bezelStyle = .rounded
        scale8xButton.setButtonType(.pushOnPushOff)
        controlsContainer.addSubview(scale8xButton)
        
        // Add apply button
        applyButton = NSButton(title: "Generate Preview", target: self, action: #selector(generatePreview))
        applyButton.translatesAutoresizingMaskIntoConstraints = false
        applyButton.bezelStyle = .rounded
        controlsContainer.addSubview(applyButton)
        
        // Add status label
        statusLabel = NSTextField(labelWithString: "Ready - Click 'Generate Preview' or 'Done' to process")
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.alignment = .center
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.isEditable = false
        statusLabel.isBordered = false
        statusLabel.backgroundColor = .clear
        controlsContainer.addSubview(statusLabel)
        
        // Add progress indicator
        progressIndicator = NSProgressIndicator()
        progressIndicator.style = .spinning
        progressIndicator.translatesAutoresizingMaskIntoConstraints = false
        progressIndicator.isHidden = true
        controlsContainer.addSubview(progressIndicator)
        
        // Add preview image view
        previewImageView = NSImageView()
        previewImageView.translatesAutoresizingMaskIntoConstraints = false
        previewImageView.imageScaling = .scaleProportionallyUpOrDown
        previewImageView.wantsLayer = true
        previewImageView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        // Lower compression resistance so image view compresses before controls
        previewImageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.addSubview(previewImageView)
        
        // Layout constraints - anchor controls to BOTTOM instead of top for Photos compatibility
        NSLayoutConstraint.activate([
            // Pin controls container to BOTTOM with fixed height (Photos extensions work better this way)
            controlsContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            controlsContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            controlsContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            controlsContainer.heightAnchor.constraint(greaterThanOrEqualToConstant: 80).withPriority(.required),
            
            // Controls within container
            scaleLabel.bottomAnchor.constraint(equalTo: controlsContainer.bottomAnchor, constant: -44),
            scaleLabel.leadingAnchor.constraint(equalTo: controlsContainer.leadingAnchor, constant: 20),
            scaleLabel.widthAnchor.constraint(equalToConstant: 45),
            
            scale2xButton.centerYAnchor.constraint(equalTo: scaleLabel.centerYAnchor),
            scale2xButton.leadingAnchor.constraint(equalTo: scaleLabel.trailingAnchor, constant: 8),
            scale2xButton.widthAnchor.constraint(equalToConstant: 50),
            
            scale4xButton.centerYAnchor.constraint(equalTo: scaleLabel.centerYAnchor),
            scale4xButton.leadingAnchor.constraint(equalTo: scale2xButton.trailingAnchor, constant: 4),
            scale4xButton.widthAnchor.constraint(equalToConstant: 50),
            
            scale8xButton.centerYAnchor.constraint(equalTo: scaleLabel.centerYAnchor),
            scale8xButton.leadingAnchor.constraint(equalTo: scale4xButton.trailingAnchor, constant: 4),
            scale8xButton.widthAnchor.constraint(equalToConstant: 50),
            
            applyButton.centerYAnchor.constraint(equalTo: scaleLabel.centerYAnchor),
            applyButton.trailingAnchor.constraint(equalTo: controlsContainer.trailingAnchor, constant: -20),
            
            statusLabel.bottomAnchor.constraint(equalTo: scaleLabel.topAnchor, constant: -10),
            statusLabel.centerXAnchor.constraint(equalTo: controlsContainer.centerXAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: controlsContainer.leadingAnchor, constant: 20),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: controlsContainer.trailingAnchor, constant: -20),
            
            progressIndicator.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -6),
            progressIndicator.centerXAnchor.constraint(equalTo: controlsContainer.centerXAnchor),
            progressIndicator.topAnchor.constraint(greaterThanOrEqualTo: controlsContainer.topAnchor, constant: 8),
            
            // Image view fills remaining space ABOVE controls
            previewImageView.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            previewImageView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            previewImageView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            previewImageView.bottomAnchor.constraint(equalTo: controlsContainer.topAnchor, constant: -8).withPriority(.defaultHigh)
        ])
        
        // Force layout immediately
        view.layoutSubtreeIfNeeded()
        print("✅ setupProgressUI complete - view frame: \(view.frame)")
    }
    
    @objc private func scaleChanged(_ sender: NSButton) {
        // Implement toggle button group behavior
        scale2xButton.state = .off
        scale4xButton.state = .off
        scale8xButton.state = .off
        sender.state = .on
        
        if sender == scale2xButton {
            scaleMultiplier = 2
        } else if sender == scale4xButton {
            scaleMultiplier = 4
        } else if sender == scale8xButton {
            scaleMultiplier = 8
        }
    }
    
    @objc private func generatePreview() {
        guard let ci = ciInput else { return }
        
        statusLabel.stringValue = "Generating \(scaleMultiplier)x preview..."
        progressIndicator.isHidden = false
        progressIndicator.startAnimation(nil)
        applyButton.isEnabled = false
        
        DispatchQueue.global(qos: .userInitiated).async {
            // Configure for preview with selected scale
            var config = SuperResQualityPreset.balanced.config
            config.scale = self.scaleMultiplier
            config.maxOutputDimension = 800 // Keep preview small
            
            let previewCI = self.processor.upscale(ciImage: ci, config: config)
            
            if let cg = self.processor.renderedCGImage(from: previewCI) {
                let rep = NSBitmapImageRep(cgImage: cg)
                let img = NSImage(size: rep.size)
                img.addRepresentation(rep)
                
                DispatchQueue.main.async {
                    self.previewImageView.image = img
                    self.statusLabel.stringValue = "✓ \(self.scaleMultiplier)x preview ready - Click 'Done' to save full resolution"
                    self.progressIndicator.stopAnimation(nil)
                    self.progressIndicator.isHidden = true
                    self.applyButton.isEnabled = true
                }
            } else {
                DispatchQueue.main.async {
                    self.statusLabel.stringValue = "Failed to generate preview"
                    self.progressIndicator.stopAnimation(nil)
                    self.progressIndicator.isHidden = true
                    self.applyButton.isEnabled = true
                }
            }
        }
    }

    // MARK: - PHContentEditingController

    func canHandle(_ adjustmentData: PHAdjustmentData) -> Bool {
        // Inspect the adjustmentData to determine whether your extension can work with past edits.
        // (Typically, you use its formatIdentifier and formatVersion properties to do this.)
        return false
    }
    
    func startContentEditing(with contentEditingInput: PHContentEditingInput, placeholderImage: NSImage) {
        print("📸 startContentEditing called")
        input = contentEditingInput
        
        // Load the image
        if let url = contentEditingInput.fullSizeImageURL {
            let orientation = CGImagePropertyOrientation(rawValue: UInt32(contentEditingInput.fullSizeImageOrientation)) ?? .up
            ciInput = CIImage(contentsOf: url)?.oriented(orientation)
            
            // Show placeholder
            previewImageView.image = placeholderImage
            statusLabel.stringValue = "Ready - Click 'Generate Preview' to see upscaled preview"
        }
    }
    
    func finishContentEditing(completionHandler: @escaping ((PHContentEditingOutput?) -> Void)) {
        print("🚀 finishContentEditing called")
        guard let input = input else {
            print("❌ No input")
            completionHandler(nil)
            return
        }
        
        // Show processing UI
        statusLabel.stringValue = "Processing SuperRes..."
        progressIndicator.isHidden = false
        progressIndicator.startAnimation(nil)
        
        // Render and provide output on a background queue
        DispatchQueue.global(qos: .userInitiated).async {
            print("🔧 Background processing started")
            
            // Create editing output from the editing input
            let output = PHContentEditingOutput(contentEditingInput: input)
            
            // Load and process the image
            if let url = input.fullSizeImageURL,
               let ciImage = CIImage(contentsOf: url) {
                
                DispatchQueue.main.async {
                    self.statusLabel.stringValue = "Upscaling image at \(self.scaleMultiplier)x..."
                }
                
                // Configure SuperRes with selected scale
                var config = SuperResQualityPreset.balanced.config
                config.scale = self.scaleMultiplier
                config.maxOutputDimension = 16384 // Allow large outputs
                
                // Process
                let outCI = self.processor.upscale(ciImage: ciImage, config: config)
                
                DispatchQueue.main.async {
                    self.statusLabel.stringValue = "Rendering output..."
                }
                
                let ctx = CIContext()
                if let cg = ctx.createCGImage(outCI, from: outCI.extent) {
                    do {
                        DispatchQueue.main.async {
                            self.statusLabel.stringValue = "Writing file..."
                        }
                        
                        try ImageWriter.write(cg, to: output.renderedContentURL, sourceURL: url)
                        let adjustmentPayload: [String: String] = ["preset": "balanced", "scale": "\(config.scale)"]
                        output.adjustmentData = PHAdjustmentData(
                            formatIdentifier: "com.example.superres",
                            formatVersion: "1.0",
                            data: try JSONEncoder().encode(adjustmentPayload)
                        )
                        
                        print("✅ Processing complete!")
                        DispatchQueue.main.async {
                            self.statusLabel.stringValue = "✓ Complete!"
                            self.progressIndicator.stopAnimation(nil)
                            self.progressIndicator.isHidden = true
                            
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                completionHandler(output)
                            }
                        }
                        return
                    } catch {
                        print("❌ Error: \(error)")
                    }
                }
            }
            
            // Error case
            DispatchQueue.main.async {
                self.statusLabel.stringValue = "Failed to process"
                self.progressIndicator.stopAnimation(nil)
                self.progressIndicator.isHidden = true
            }
            completionHandler(nil)
        }
    }

    var shouldShowCancelConfirmation: Bool {
        // Determines whether a confirmation to discard changes should be shown to the user on cancel.
        // (Typically, this should be "true" if there are any unsaved changes.)
        return false
    }

    func cancelContentEditing() {
        // Clean up temporary files, etc.
        // May be called after finishContentEditingWithCompletionHandler: while you prepare output.
    }

}
