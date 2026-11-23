# Bundled fonts

Inter is bundled as an asset; the app never fetches fonts at runtime
(design.md section 3).

| File | Weight | SHA-256 |
|---|---|---|
| Inter-Regular.ttf | 400 | 40d692fce188e4471e2b3cba937be967878f631ad3ebbbdcd587687c7ebe0c82 |
| Inter-Medium.ttf | 500 | 97ad806f526e41546d46365bb3a393145f75b7b1568913db74549ad8b8dba872 |
| Inter-SemiBold.ttf | 600 | 78a843fade9d4612a5567302fb595b56976eb5fcebf4fea5a5912d638bafcde3 |
| OFL.txt | licence | 262481e844521b326f5ecd053e59b98c8b2da78c8ee1bdbb6e8174305e54935a |

Source: https://github.com/rsms/inter/releases/download/v4.1/Inter-4.1.zip
(`extras/ttf/Inter-{Regular,Medium,SemiBold}.ttf` and `LICENSE.txt`), downloaded
2026-11-23. Weights verified from the fonts' `OS/2.usWeightClass` table.

The licence is the SIL Open Font License 1.1, kept verbatim as `OFL.txt` next to
the fonts as the licence requires.

The `fonts:` entry in `pubspec.yaml` is added by Slice 0A, not here.
