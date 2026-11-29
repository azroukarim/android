import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:myiptv_pro/data/subtitles.dart';

void main() {
  test('keeps UTF-8 Arabic', () {
    const text = 'مرحبا بالعالم';
    expect(decodeSubtitle(utf8.encode(text)), text);
  });

  test('decodes CP1256 Arabic when the language is Arabic', () {
    final bytes = [0xE3, 0xD1, 0xCD, 0xC8, 0xC7];
    expect(decodeSubtitle(bytes, language: 'ar'), 'مرحبا');
  });

  test('decodes CP1252 French when the language is French', () {
    final bytes = [0x63, 0x61, 0x66, 0xE9];
    expect(decodeSubtitle(bytes, language: 'fr'), 'café');
  });

  test('accepts a real Arabic subtitle when Arabic is requested', () {
    const text =
        'إذا قال أحد إنها حكاية سعيدة صغيرة، وإذا أخبرك أحد أنني مجرد رجل '
        'عادي، متوسط، فسأخبرك أنهم جميعا مخطئون.';
    expect(SubtitleService.contentMatchesLanguage(text, 'ar'), isTrue);
  });

  test('rejects a Persian subtitle mislabelled as Arabic', () {
    const text =
        'این یک زیرنویس فارسی است که برای آزمایش نوشته شده و باید رد شود '
        'چون کاربر زبان عربی را انتخاب کرده است.';
    expect(SubtitleService.contentMatchesLanguage(text, 'ar'), isFalse);
  });

  test('keeps Persian subtitles when Persian is requested', () {
    const text = 'این یک زیرنویس فارسی است که برای آزمایش نوشته شده است.';
    expect(SubtitleService.contentMatchesLanguage(text, 'fa'), isTrue);
  });
}
