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
    private var maxDimension: CGFloat = 8192 // Maximum output dimension
    
    // UI Elements - will be added programmatically
    private var progressIndicator: NSProgressIndicator!
    private var statusLabel: NSTextField!
    private var previewImageView: NSImageView!
    private var applyButton: NSButton!
    private var maxDimensionField: NSTextField!

    override func viewDidLoad() {
        super.viewDidLoad()
        print("🎬 PhotoEditingViewController viewDidLoad")
        setupProgressUI()
    }
    
    private func setupProgressUI() {
        // Add max dimension field
        let dimensionLabel = NSTextField(labelWithString: "Max dimension:")
        dimensionLabel.translatesAutoresizingMaskIntoConstraints = false
        dimensionLabel.alignment = .right
        dimensionLabel.font = .systemFont(ofSize: 11)
        view.addSubview(dimensionLabel)
        
        maxDimensionField = NSTextField(string: "8192")
        maxDimensionField.translatesAutoresizingMaskIntoConstraints = false
        maxDimensionField.placeholderString = "Max pixels"
        maxDimensionField.font = .systemFont(ofSize: 11)
        maxDimensionField.target = self
        maxDimensionField.action = #selector(maxDimensionChanged)
        view.addSubview(maxDimensionField)
        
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
            dimensionLabel.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            dimensionLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            dimensionLabel.widthAnchor.constraint(equalToConstant: 100),
            
            maxDimensionField.centerYAnchor.constraint(equalTo: dimensionLabel.centerYAnchor),
            maxDimensionField.leadingAnchor.constraint(equalTo: dimensionLabel.trailingAnchor, constant: 8),
            maxDimensionField.widthAnchor.constraint(equalToConstant: 80),
            
            applyButton.centerYAnchor.constraint(equalTo: dimensionLabel.centerYAnchor),
            applyButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            
            statusLabel.topAnchor.constraint(equalTo: dimensionLabel.bottomAnchor, constant: 12),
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
    
    @objc private func maxDimensionChanged() {
        if let value = Double(maxDimensionField.stringValue) {
            maxDimension = CGFloat(max(512, min(value, 16384))) // Clamp between 512 and 16384
            maxDimensionField.stringValue = String(Int(maxDimension))
        }
    }
    
    @objc private func generatePreview() {
        guard let ci = ciInput else { return }
        
        statusLabel.stringValue = "Generating preview..."
        progressIndicator.isHidden = false
        progressIndicator.startAnimation(nil)
        applyButton.isEnabled = false
        
        DispatchQueue.global(qos: .userInitiated).async {
            // Generate a smaller preview
            let previewCI = self.processor.makePreview(ciImage: ci, preset: .balanced, targetMaxDimension: 800)
            
            if let cg = self.processor.renderedCGImage(from: previewCI) {
                let rep = NSBitmapImageRep(cgImage: cg)
                let img = NSImage(size: rep.size)
                img.addRepresentation(rep)
                
                DispatchQueue.main.async {
                    self.previewImageView.image = img
                    self.statusLabel.stringValue = "Preview ready - Click 'Done' to save full resolution"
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
                    self.statusLabel.stringValue = "Upscaling image..."
                }
                
                // Configure SuperRes
                var config = SuperResQualityPreset.balanced.config
                let recommended = SuperRes.recommendedScale(
                    for: ciImage.extent,
                    desiredScale: config.scale,
                    maxOutputDimension: self.maxDimension
                )
                config.scale = recommended
                config.maxOutputDimension = self.maxDimension
                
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
