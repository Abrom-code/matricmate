import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:matricmate/common/widgets/appbar/appbar.dart';
import 'package:matricmate/utils/constants/colors.dart';
import 'package:matricmate/utils/constants/sizes.dart';
import 'package:matricmate/utils/helpers/helper_functions.dart';

/// Shown as a defensive fallback if a user with an already active Premium
/// account ever reaches a payment/verification route.
class AlreadyPremiumView extends StatelessWidget {
  const AlreadyPremiumView({super.key, this.title = 'Premium Active'});

  final String title;

  @override
  Widget build(BuildContext context) {
    final isDark = AppHelperFunctions.isDark(context);

    return Scaffold(
      appBar: Appbar(
        showBackArrow: true,
        leadingOnPressed: () {
          if (Navigator.canPop(context)) {
            Get.back();
          } else {
            Get.until((route) => route.isFirst);
          }
        },
        title: Text(
          title,
          style: Theme.of(
            context,
          ).textTheme.headlineSmall!.apply(color: AppColors.white),
        ),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSizes.defaultSpace),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 84,
                  height: 84,
                  decoration: BoxDecoration(
                    color: const Color(0xFF10B981).withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                  ),
                  child: const Center(
                    child: Icon(
                      Icons.verified_rounded,
                      size: 46,
                      color: Color(0xFF10B981),
                    ),
                  ),
                ),
                const SizedBox(height: AppSizes.spaceBtwItems),
                Text(
                  'You Already Have Premium',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Your Premium subscription is already active. All courses, exams, notes, pilot exams, and challenges are unlocked.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.5,
                    color: isDark ? AppColors.darkGrey : AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: AppSizes.spaceBtwSections),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton.icon(
                    onPressed: () {
                      if (Navigator.canPop(context)) {
                        Get.back();
                      } else {
                        Get.until((route) => route.isFirst);
                      }
                    },
                    icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
                    label: const Text('Back to App'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
