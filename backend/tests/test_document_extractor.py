import sys
import types
import unittest
from unittest.mock import MagicMock, patch

from PIL import Image

from app.services.document_processor import extractor


class _FakePaddleResult(dict):
    @property
    def json(self):
        return {"res": {"rec_texts": ["Alpha", "Beta"]}}


class DocumentExtractorTests(unittest.TestCase):
    def test_preprocess_for_paddle_preserves_grayscale_detail(self):
        image = Image.linear_gradient("L").resize((4000, 1200))

        processed = extractor._preprocess_for_ocr(image, provider="paddle")

        self.assertEqual(processed.mode, "L")
        self.assertLessEqual(max(processed.size), extractor._MAX_OCR_IMAGE_SIDE)
        populated_bins = sum(1 for count in processed.histogram() if count)
        self.assertGreater(populated_bins, 2)

    def test_preprocess_for_tesseract_binarizes_output(self):
        image = Image.linear_gradient("L").resize((3200, 1000))

        processed = extractor._preprocess_for_ocr(image, provider="tesseract")

        self.assertEqual(processed.mode, "L")
        self.assertLessEqual(max(processed.size), extractor._MAX_OCR_IMAGE_SIDE)
        populated_bins = [index for index, count in enumerate(processed.histogram()) if count]
        self.assertTrue(set(populated_bins).issubset({0, 255}))

    def test_extract_paddle_text_supports_paddleocr_v3_result_shape(self):
        text = extractor._extract_paddle_text([{"rec_texts": ["First line", "Second line"]}])

        self.assertEqual(text, "First line\nSecond line")

    def test_extract_paddle_text_supports_result_json_fallback(self):
        text = extractor._extract_paddle_text([_FakePaddleResult()])

        self.assertEqual(text, "Alpha\nBeta")

    def test_extract_paddle_text_supports_legacy_result_shape(self):
        legacy_result = [[
            [[[0, 0], [1, 0], [1, 1], [0, 1]], ("Hello", 0.99)],
            [[[0, 0], [1, 0], [1, 1], [0, 1]], ("World", 0.98)],
        ]]

        text = extractor._extract_paddle_text(legacy_result)

        self.assertEqual(text, "Hello\nWorld")

    def test_extract_with_paddle_returns_empty_on_timeout(self):
        image = Image.new("L", (200, 100), color=255)

        with patch.object(
            extractor,
            "_run_with_timeout",
            side_effect=extractor.OCRTimeoutError("OCR timed out after 15s"),
        ):
            text = extractor._extract_with_paddle(image)

        self.assertEqual(text, "")

    def test_extract_with_paddle_retries_downscaled_image_after_timeout(self):
        image = Image.new("L", (1800, 1200), color=255)
        calls: list[tuple[int, int]] = []

        def _fake_predict(_paddle, image_path):
            with Image.open(image_path) as saved_image:
                calls.append(saved_image.size)
            if len(calls) == 1:
                raise extractor.OCRTimeoutError("OCR timed out after 13s")
            return {"rec_texts": ["Recovered text"]}

        with patch.object(extractor, "_get_paddle_ocr", return_value=object()):
            with patch.object(extractor.settings, "ocr_timeout_seconds", 13):
                with patch.object(extractor, "_predict_with_paddle", side_effect=_fake_predict):
                    text = extractor._extract_with_paddle(image)

        self.assertEqual(text, "Recovered text")
        self.assertEqual(calls[0], (1800, 1200))
        self.assertEqual(calls[1], (1200, 800))

    def test_extract_with_paddle_retries_downscaled_image_after_empty_result(self):
        image = Image.new("L", (1800, 1200), color=255)
        calls: list[tuple[int, int]] = []

        def _fake_predict(_paddle, image_path):
            with Image.open(image_path) as saved_image:
                calls.append(saved_image.size)
            if len(calls) == 1:
                return {"rec_texts": []}
            return {"rec_texts": ["Recovered text"]}

        with patch.object(extractor, "_get_paddle_ocr", return_value=object()):
            with patch.object(extractor, "_predict_with_paddle", side_effect=_fake_predict):
                text = extractor._extract_with_paddle(image)

        self.assertEqual(text, "Recovered text")
        self.assertEqual(calls[0], (1800, 1200))
        self.assertEqual(calls[1], (1200, 800))

    def test_get_paddle_ocr_uses_tuned_cpu_friendly_config(self):
        fake_ocr = object()
        fake_paddle_cls = MagicMock(return_value=fake_ocr)
        fake_paddle_module = types.SimpleNamespace(PaddleOCR=fake_paddle_cls)

        with patch.object(extractor, "_PADDLE_OCR", None):
            with patch.object(extractor, "_PADDLE_IMPORT_ERROR", None):
                with patch.object(
                    extractor.settings,
                    "ocr_paddle_detection_model_name",
                    "PP-OCRv5_mobile_det",
                ):
                    with patch.object(
                        extractor.settings,
                        "ocr_paddle_recognition_model_name",
                        "en_PP-OCRv5_mobile_rec",
                    ):
                        with patch.object(extractor.settings, "ocr_paddle_cpu_threads", 3):
                            with patch.object(
                                extractor.settings,
                                "ocr_paddle_det_limit_side_len",
                                900,
                            ):
                                with patch.dict(sys.modules, {"paddleocr": fake_paddle_module}):
                                    ocr = extractor._get_paddle_ocr()

        self.assertIs(ocr, fake_ocr)
        fake_paddle_cls.assert_called_once()
        self.assertEqual(
            fake_paddle_cls.call_args.kwargs["text_detection_model_name"],
            "PP-OCRv5_mobile_det",
        )
        self.assertEqual(
            fake_paddle_cls.call_args.kwargs["text_recognition_model_name"],
            "en_PP-OCRv5_mobile_rec",
        )
        self.assertEqual(fake_paddle_cls.call_args.kwargs["cpu_threads"], 3)
        self.assertEqual(
            fake_paddle_cls.call_args.kwargs["text_det_limit_side_len"],
            900,
        )

    def test_extract_with_tesseract_retries_downscaled_image_after_timeout(self):
        image = Image.new("L", (1800, 1200), color=255)
        calls: list[tuple[tuple[int, int], int]] = []

        def _fake_tesseract(img, **kwargs):
            calls.append((img.size, kwargs["timeout"]))
            if len(calls) == 1:
                raise RuntimeError("Tesseract process timeout")
            return "Recovered text"

        with patch.object(extractor.settings, "ocr_tesseract_timeout_seconds", 11):
            with patch(
                "app.services.document_processor.extractor.pytesseract.image_to_string",
                side_effect=_fake_tesseract,
            ):
                text = extractor._extract_with_tesseract(image)

        self.assertEqual(text, "Recovered text")
        self.assertEqual(calls[0], ((1800, 1200), 11))
        self.assertEqual(calls[1][1], 11)
        self.assertLess(max(calls[1][0]), max(calls[0][0]))

    def test_extract_with_tesseract_returns_empty_after_repeated_timeout(self):
        image = Image.new("L", (1800, 1200), color=255)

        with patch.object(extractor.settings, "ocr_tesseract_timeout_seconds", 9):
            with patch(
                "app.services.document_processor.extractor.pytesseract.image_to_string",
                side_effect=RuntimeError("Tesseract process timeout"),
            ):
                text = extractor._extract_with_tesseract(image)

        self.assertEqual(text, "")

    def test_extract_with_doctr_returns_empty_on_timeout(self):
        image = Image.new("RGB", (200, 100), color=(255, 255, 255))

        with patch.object(
            extractor,
            "_run_with_timeout",
            side_effect=extractor.OCRTimeoutError("OCR timed out after 15s"),
        ):
            text = extractor._extract_with_doctr(image)

        self.assertEqual(text, "")

    def test_extract_with_doctr_retries_downscaled_image_after_timeout(self):
        image = Image.new("RGB", (1800, 1200), color=(255, 255, 255))
        calls: list[tuple[int, int]] = []

        def _fake_predict(_doctr, attempt_img):
            calls.append(attempt_img.size)
            if len(calls) == 1:
                raise extractor.OCRTimeoutError("OCR timed out after 13s")
            return object()

        with patch.object(extractor, "_get_doctr_ocr", return_value=object()):
            with patch.object(extractor.settings, "ocr_timeout_seconds", 13):
                with patch.object(extractor, "_predict_with_doctr", side_effect=_fake_predict):
                    with patch.object(extractor, "_extract_doctr_text", return_value="Recovered text"):
                        text = extractor._extract_with_doctr(image)

        self.assertEqual(text, "Recovered text")
        self.assertEqual(calls[0], (1800, 1200))
        self.assertEqual(calls[1], (1200, 800))

    def test_predict_with_doctr_uses_uint8_rgb_page_batch(self):
        image = Image.new("RGB", (50, 40), color=(12, 34, 56))
        batches = []

        def _fake_doctr(batch):
            batches.append(batch)
            return "ok"

        result = extractor._predict_with_doctr(_fake_doctr, image)

        self.assertEqual(result, "ok")
        self.assertEqual(len(batches), 1)
        self.assertEqual(len(batches[0]), 1)
        self.assertEqual(batches[0][0].shape, (40, 50, 3))
        self.assertEqual(str(batches[0][0].dtype), "uint8")

    def test_extract_doctr_text_extracts_words_from_result(self):
        # Mock Doctr result structure
        mock_word = type('Word', (), {'value': 'Hello'})()
        mock_line = type('Line', (), {'words': [mock_word]})()
        mock_block = type('Block', (), {'lines': [mock_line]})()
        mock_page = type('Page', (), {'blocks': [mock_block]})()
        mock_result = type('Result', (), {'pages': [mock_page]})()

        text = extractor._extract_doctr_text(mock_result)

        self.assertEqual(text, "Hello")

    def test_extract_doctr_text_prefers_rendered_output(self):
        mock_result = type("Result", (), {"render": lambda self: "First line\nSecond line"})()

        text = extractor._extract_doctr_text(mock_result)

        self.assertEqual(text, "First line\nSecond line")

    def test_extract_doctr_text_handles_empty_result(self):
        text = extractor._extract_doctr_text(None)
        self.assertEqual(text, "")

        text = extractor._extract_doctr_text(type('Result', (), {})())
        self.assertEqual(text, "")

    def test_ocr_image_prefers_doctr_and_falls_back_to_paddle(self):
        image = Image.new("RGB", (200, 100), color=(255, 255, 255))
        calls: list[str] = []

        def _same_image(img, provider):
            return img

        def _empty_doctr(_img):
            calls.append("doctr")
            return ""

        def _paddle_text(_img):
            calls.append("paddle")
            return "Recovered text"

        with patch.object(extractor.settings, "ocr_provider", "doctr"):
            with patch.object(extractor, "_preprocess_for_ocr", side_effect=_same_image):
                with patch.object(extractor, "_extract_with_doctr", side_effect=_empty_doctr):
                    with patch.object(extractor, "_extract_with_paddle", side_effect=_paddle_text):
                        with patch.object(extractor, "_extract_with_tesseract", return_value=""):
                            text = extractor._ocr_image(image)

        self.assertEqual(text, "Recovered text")
        self.assertEqual(calls, ["doctr", "paddle"])


if __name__ == "__main__":
    unittest.main()
