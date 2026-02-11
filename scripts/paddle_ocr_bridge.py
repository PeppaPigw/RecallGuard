#!/usr/bin/env python3

import argparse
import base64
import json
import sys
from typing import Any, Dict, List, Optional


def _healthcheck() -> int:
    try:
        import numpy as _  # noqa: F401
        import cv2 as _  # noqa: F401
        from paddleocr import PaddleOCR as _  # noqa: F401
    except Exception as exc:  # pragma: no cover
        sys.stderr.write(f"paddle dependencies missing: {exc}\n")
        return 2
    sys.stdout.write("ok\n")
    return 0


def _decode_image(image_b64: str):
    import numpy as np
    import cv2

    image_bytes = base64.b64decode(image_b64)
    arr = np.frombuffer(image_bytes, dtype=np.uint8)
    image = cv2.imdecode(arr, cv2.IMREAD_COLOR)
    if image is None:
        raise ValueError("failed to decode image")
    return image


def _bbox_norm(points: List[List[float]], width: int, height: int) -> Optional[Dict[str, float]]:
    if not points or width <= 0 or height <= 0:
        return None

    xs = [float(p[0]) for p in points if len(p) >= 2]
    ys = [float(p[1]) for p in points if len(p) >= 2]
    if not xs or not ys:
        return None

    min_x = max(0.0, min(xs))
    max_x = max(0.0, max(xs))
    min_y = max(0.0, min(ys))
    max_y = max(0.0, max(ys))

    return {
        "x": min_x / float(width),
        "y": 1.0 - (max_y / float(height)),
        "w": max(0.0, (max_x - min_x) / float(width)),
        "h": max(0.0, (max_y - min_y) / float(height)),
    }


def _parse_results(result: Any, width: int, height: int) -> Dict[str, Any]:
    blocks: List[Dict[str, Any]] = []

    lines = []
    if isinstance(result, list) and result:
        if isinstance(result[0], list):
            lines = result[0]
        else:
            lines = result

    for item in lines:
        if not isinstance(item, list) or len(item) < 2:
            continue

        points = item[0] if isinstance(item[0], list) else []
        rec = item[1]
        if not isinstance(rec, (list, tuple)) or len(rec) < 2:
            continue

        text = str(rec[0]).strip()
        try:
            confidence = float(rec[1])
        except Exception:
            confidence = 0.0

        if not text:
            continue

        blocks.append(
            {
                "text": text,
                "confidence": confidence,
                "bbox_norm": _bbox_norm(points, width=width, height=height),
            }
        )

    joined_text = "\n".join(block["text"] for block in blocks)
    confidence_avg = 0.0
    if blocks:
        confidence_avg = sum(float(block["confidence"]) for block in blocks) / float(len(blocks))

    return {
        "blocks": blocks,
        "joined_text": joined_text,
        "confidence_avg": confidence_avg,
    }


def _main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--healthcheck", action="store_true")
    args = parser.parse_args()

    if args.healthcheck:
        return _healthcheck()

    try:
        payload = json.load(sys.stdin)
    except Exception as exc:
        sys.stderr.write(f"invalid input json: {exc}\n")
        return 3

    image_b64 = str(payload.get("image_base64", "")).strip()
    language_hints = payload.get("language_hints") or []
    language = "en"
    if isinstance(language_hints, list) and language_hints:
        first = str(language_hints[0]).lower()
        if first.startswith("zh"):
            language = "ch"
        elif first.startswith("ja"):
            language = "japan"
        elif first.startswith("ko"):
            language = "korean"

    if not image_b64:
        sys.stderr.write("missing image_base64\n")
        return 4

    try:
        image = _decode_image(image_b64)
    except Exception as exc:
        sys.stderr.write(f"image decode failed: {exc}\n")
        return 5

    height, width = image.shape[0], image.shape[1]

    try:
        from paddleocr import PaddleOCR

        ocr = PaddleOCR(
            use_angle_cls=False,
            lang=language,
            show_log=False,
        )
        result = ocr.ocr(image, cls=False)
        output = _parse_results(result=result, width=width, height=height)
    except Exception as exc:
        sys.stderr.write(f"paddle ocr failed: {exc}\n")
        return 6

    sys.stdout.write(json.dumps(output, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(_main())
