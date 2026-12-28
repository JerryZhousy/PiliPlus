import 'package:PiliPlus/utils/update.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Update.selectLatestRelease', () {
    test('skips draft and prerelease entries', () {
      final selected = Update.selectLatestRelease([
        {'tag_name': 'v2.2.2-draft', 'draft': true, 'prerelease': false},
        {'tag_name': 'v2.2.2-pre', 'draft': false, 'prerelease': true},
        {'tag_name': 'v2.2.2-graygoo.100', 'draft': false, 'prerelease': false},
      ]);
      expect(selected?['tag_name'], 'v2.2.2-graygoo.100');
    });

    test('returns null when no stable release exists', () {
      final selected = Update.selectLatestRelease([
        {'tag_name': 'v2.2.2-pre', 'draft': false, 'prerelease': true},
      ]);
      expect(selected, isNull);
    });
  });

  group('Update.isReleaseUpToDate', () {
    test('detects newer build code under the same base version', () {
      final upToDate = Update.isReleaseUpToDate(
        {
          'tag_name': 'v2.2.2-graygoo.101',
          'target_commitish': 'abcdef1234567890abcdef1234567890abcdef12',
        },
        releaseName: 'PiliPlus 2.2.2.graygoo+101',
        currentVersionCode: 100,
        currentBuildTime: 1000,
        currentCommitHash: '1234567890abcdef1234567890abcdef12345678',
      );
      expect(upToDate, isFalse);
    });

    test('treats higher local build code as up to date', () {
      final upToDate = Update.isReleaseUpToDate(
        {
          'tag_name': 'v2.2.2-graygoo.100',
          'target_commitish': 'abcdef1234567890abcdef1234567890abcdef12',
        },
        releaseName: 'PiliPlus 2.2.2.graygoo+100',
        currentVersionCode: 101,
        currentBuildTime: 1000,
        currentCommitHash: '1234567890abcdef1234567890abcdef12345678',
      );
      expect(upToDate, isTrue);
    });

    test('compares commit hash when build codes match', () {
      final sameCommit = Update.isReleaseUpToDate(
        {
          'tag_name': 'v2.2.2-graygoo.100',
          'target_commitish': 'abcdef1234567890abcdef1234567890abcdef12',
        },
        releaseName: 'PiliPlus 2.2.2.graygoo+100',
        currentVersionCode: 100,
        currentBuildTime: 1000,
        currentCommitHash: 'abcdef1234567890abcdef1234567890abcdef12',
      );
      final diffCommit = Update.isReleaseUpToDate(
        {
          'tag_name': 'v2.2.2-graygoo.100',
          'target_commitish': 'abcdef1234567890abcdef1234567890abcdef12',
        },
        releaseName: 'PiliPlus 2.2.2.graygoo+100',
        currentVersionCode: 100,
        currentBuildTime: 1000,
        currentCommitHash: '1111111111111111111111111111111111111111',
      );
      expect(sameCommit, isTrue);
      expect(diffCommit, isFalse);
    });

    test('falls back to commit hash when release name has no build code', () {
      final upToDate = Update.isReleaseUpToDate(
        {
          'tag_name': 'v2.2.2-custom',
          'target_commitish': 'abcdef1234567890abcdef1234567890abcdef12',
        },
        releaseName: 'PiliPlus Custom',
        currentVersionCode: 100,
        currentBuildTime: 1000,
        currentCommitHash: '1111111111111111111111111111111111111111',
      );
      expect(upToDate, isFalse);
    });

    test('falls back to buildTime when neither build code nor SHA is present', () {
      final upToDate = Update.isReleaseUpToDate(
        {
          'tag_name': 'v2.2.2',
          'target_commitish': 'main',
          'created_at': '2026-12-01T00:00:00Z',
        },
        releaseName: 'PiliPlus 2.2.2',
        currentVersionCode: 100,
        currentBuildTime: 1000,
        currentCommitHash: '1111111111111111111111111111111111111111',
      );
      expect(upToDate, isFalse);
    });
  });
}
