# ios-camera-scanner

Swift iOS camera controller with document scanning, QR/barcode reading, and ML-powered text recognition using Apple's Vision framework.

## Features
- Document scanning with edge detection
- QR code and barcode scanning
- OCR text recognition (Vision framework)
- Business card / receipt scanning
- Live camera preview with SwiftUI
- Image cropping and perspective correction
- Export to PDF / JPEG

## Tech Stack
- Swift 5.10+
- iOS 16+
- AVFoundation (camera)
- Vision.framework (ML recognition)
- VisionKit (document scanner)
- SwiftUI

## Database Schema

```sql
CREATE TABLE scans (
  id          INTEGER PRIMARY KEY AUTOINCREMENT,
  type        TEXT NOT NULL, -- document, qr, barcode, text
  content     TEXT,
  image_path  TEXT,
  confidence  REAL,
  scanned_at  INTEGER DEFAULT (unixepoch())
);

CREATE TABLE scan_exports (
  id         INTEGER PRIMARY KEY AUTOINCREMENT,
  scan_id    INTEGER NOT NULL,
  format     TEXT NOT NULL, -- pdf, jpeg, png
  file_path  TEXT NOT NULL,
  created_at INTEGER DEFAULT (unixepoch()),
  FOREIGN KEY (scan_id) REFERENCES scans(id)
);
```

## API Reference

| Method | Endpoint | Description |
|--------|----------|-------------|
| POST | /api/v1/scan/ocr | OCR text from image (base64) |
| POST | /api/v1/scan/barcode | Decode barcode from image |
| POST | /api/v1/scan/document | Scan & correct document |
| GET  | /api/v1/scans | List scan history |

## Quick Start
```bash
./init.sh
open ios-camera-scanner.xcodeproj
```
