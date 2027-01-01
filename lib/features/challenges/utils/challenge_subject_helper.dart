import 'package:flutter/material.dart';
import 'package:matricmate/features/challenges/constants/challenge_colors.dart';
import 'package:matricmate/utils/constants/colors.dart';

/// Visual metadata (icon & semantic color) for a subject in the unified Challenges UI.
class ChallengeSubjectVisual {
  const ChallengeSubjectVisual({
    required this.icon,
    required this.color,
  });

  final IconData icon;
  final Color color;
}

/// Resolves consistent icons, display names, and theme-aligned accent colors per subject.
class ChallengeSubjectHelper {
  ChallengeSubjectHelper._();

  /// Normalizes challenge-facing subject names (`SAT` -> `Aptitude`).
  static String displaySubjectName(
    String? subjectName, {
    String fallback = 'Subject',
  }) {
    final trimmed = (subjectName ?? '').trim();
    if (trimmed.isEmpty) return fallback;
    if (trimmed.toUpperCase() == 'SAT') return 'Aptitude';
    return trimmed;
  }

  static ChallengeSubjectVisual forSubject(String? subjectName) {
    final lower = (subjectName ?? '').trim().toLowerCase();

    if (lower.isEmpty || lower == 'all') {
      return const ChallengeSubjectVisual(
        icon: Icons.grid_view_rounded,
        color: AppColors.primary,
      );
    }
    if (lower.contains('math')) {
      return const ChallengeSubjectVisual(
        icon: Icons.calculate_rounded,
        color: Color(0xFF0F766E),
      );
    }
    if (lower.contains('phys')) {
      return const ChallengeSubjectVisual(
        icon: Icons.hub_outlined,
        color: ChallengeColors.accent,
      );
    }
    if (lower.contains('chem')) {
      return const ChallengeSubjectVisual(
        icon: Icons.science_rounded,
        color: AppColors.primary,
      );
    }
    if (lower.contains('bio')) {
      return const ChallengeSubjectVisual(
        icon: Icons.biotech_rounded,
        color: ChallengeColors.completed,
      );
    }
    if (lower.contains('eng')) {
      return const ChallengeSubjectVisual(
        icon: Icons.menu_book_rounded,
        color: ChallengeColors.scheduled,
      );
    }
    if (lower.contains('sat') || lower.contains('aptitude')) {
      return const ChallengeSubjectVisual(
        icon: Icons.psychology_rounded,
        color: Color(0xFF0EA5E9),
      );
    }
    if (lower.contains('geo')) {
      return const ChallengeSubjectVisual(
        icon: Icons.public_rounded,
        color: Color(0xFF059669),
      );
    }
    if (lower.contains('hist')) {
      return const ChallengeSubjectVisual(
        icon: Icons.account_balance_rounded,
        color: ChallengeColors.bronze,
      );
    }
    if (lower.contains('econ')) {
      return const ChallengeSubjectVisual(
        icon: Icons.trending_up_rounded,
        color: ChallengeColors.accent,
      );
    }

    return const ChallengeSubjectVisual(
      icon: Icons.auto_stories_rounded,
      color: AppColors.primary,
    );
  }
}
