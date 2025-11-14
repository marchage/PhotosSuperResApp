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

    // Initialize without NIB
    init() {
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }
    
    override func loadView() {
        // Create the main view
        self.view = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        print("🎬 PhotoEditingViewController viewDidLoad")
        setupProgressUI()
    }
    
    private func setupProgressUI() {
        // Add scale selector label
        let scaleLabel = NSTextField(labelWithString: "Scale:")
        scaleLabel.translatesAutoresizingMaskIntoConstraints = false
        scaleLabel.alignment = .right
        scaleLabel.font = .systemFont(ofSize: 12)
        view.addSubview(scaleLabel)
        
        // Add radio buttons for scale selection
        scale2xButton = NSButton(radioButtonWithTitle: "2x", target: self, action: #selector(scaleChanged))
        scale2xButton.translatesAutoresizingMaskIntoConstraints = false
        scale2xButton.state = .on
        view.addSubview(scale2xButton)
        
        scale4xButton = NSButton(radioButtonWithTitle: "4x", target: self, action: #selector(scaleChanged))
        scale4xButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scale4xButton)
        
        scale8xButton = NSButton(radioButtonWithTitle: "8x", target: self, action: #selector(scaleChanged))
        scale8xButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scale8xButton)
        
        // Add preview image view
        previewImageView = NSImageView()
        previewImageView.translatesAutoresizingMaskIntoConstraints = false
        previewImageView.imageScaling = .scaleProportionallyUpOrDown
        previewImageView.wantsLayer = true
        previewImageView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        view.addSubview(previewImageView)
        
        // Add apply button
        applyButton = NSButton(title: "Generate Preview", target: self, action: #selector(generatePreview))
        applyButton.translatesAutoresizingMaskIntoConstraints = false
        applyButton.bezelStyle = .rounded
        view.addSubview(applyButton)
        
        // Add progress indicator
        progressIndicator = NSProgressIndicator()
        progressIndicator.style = .spinning
        progressIndicator.translatesAutoresizingMaskIntoConstraints = false
        progressIndicator.isHidden = true
        view.addSubview(progressIndicator)
        
        // Add status label
        statusLabel = NSTextField(labelWithString: "Ready - Click 'Generate Preview' or 'Done' to process")
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.alignment = .center
        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.isEditable = false
        statusLabel.isBordered = false
        statusLabel.backgroundColor = .clear
        view.addSubview(statusLabel)
        
        // Layout constraints
        NSLayoutConstraint.activate([
            scaleLabel.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            scaleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            scaleLabel.widthAnchor.constraint(equalToConstant: 50),
            
            scale2xButton.centerYAnchor.constraint(equalTo: scaleLabel.centerYAnchor),
            scale2xButton.leadingAnchor.constraint(equalTo: scaleLabel.trailingAnchor, constant: 8),
            
            scale4xButton.centerYAnchor.constraint(equalTo: scaleLabel.centerYAnchor),
            scale4xButton.leadingAnchor.constraint(equalTo: scale2xButton.trailingAnchor, constant: 8),
            
            scale8xButton.centerYAnchor.constraint(equalTo: scaleLabel.centerYAnchor),
            scale8xButton.leadingAnchor.constraint(equalTo: scale4xButton.trailingAnchor, constant: 8),
            
            applyButton.centerYAnchor.constraint(equalTo: scaleLabel.centerYAnchor),
            applyButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            
            statusLabel.topAnchor.constraint(equalTo: scaleLabel.bottomAnchor, constant: 12),
            statusLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 20),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -20),
            
            progressIndicator.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 8),
            progressIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            
            previewImageView.topAnchor.constraint(equalTo: progressIndicator.bottomAnchor, constant: 12),
            previewImageView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            previewImageView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            previewImageView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -20)
        ])
    }
    
    @objc private func scaleChanged() {
        if scale2xButton.state == .on {
            scaleMultiplier = 2
        } else if scale4xButton.state == .on {
            scaleMultiplier = 4
        } else if scale8xButton.state == .on {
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
