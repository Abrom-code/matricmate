import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:iconsax_flutter/iconsax_flutter.dart';
import 'package:matricmate/common/widgets/tiles/list_tile.dart';
import 'package:matricmate/data/services/payment_config_service.dart';
import 'package:matricmate/features/exam/controllers/syncing_controller.dart';
import 'package:matricmate/features/personalization/controllers/user_controller.dart';
import 'package:matricmate/routes/app_routes.dart';
import 'package:matricmate/utils/constants/colors.dart';
import 'package:matricmate/utils/helpers/helper_functions.dart';
import 'package:matricmate/utils/helpers/test_access_helper.dart';
import 'package:matricmate/utils/helpers/toast_helper.dart';
import 'package:matricmate/utils/themes/theme_controller.dart';

class AccountSettings extends StatelessWidget {
  const AccountSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final dark = AppHelperFunctions.isDark(context);
    final userCtrl = UserController.instance;

    return Obx(() {
      final user = userCtrl.user.value;
      final isAdmin = userCtrl.isAdmin.value;
      final needsUpgrade = !isAdmin && user.needsUpgrade;
      final isPending = !isAdmin && user.isPending;
      final checking = userCtrl.isCheckingPayment.value;
      final divider = Divider(
        height: 1,
        thickness: 0.8,
        indent: 58,
        color: dark
            ? Colors.white.withValues(alpha: 0.06)
            : const Color(0xFFF1F5F9),
      );

      return Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          color: dark ? AppColors.darkCard : AppColors.white,
          border: Border.all(
            color: dark ? AppColors.darkBorder : const Color(0xFFE2E8F0),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.2 : 0.04),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          children: [
            AppListTile(
              icon: const Icon(Iconsax.user_edit_copy, size: 18),
              title: 'Edit Profile',
              trailing: const Icon(
                Icons.chevron_right_rounded,
                color: AppColors.textSecondary,
                size: 20,
              ),
              onTap: () => Get.toNamed(Routes.editProfile),
            ),
            divider,
            if (needsUpgrade) ...[
              Obx(() {
                final price = PaymentConfigService.instance
                    .getPriceForPlan('1_year', 200);
                return AppListTile(
                  icon: const Icon(
                    Icons.card_membership_rounded,
                    color: AppColors.primary,
                    size: 20,
                  ),
                  title: 'Unlock Full Access',
                  subtitle: '$price ETB / Year',
                  trailing: const Icon(
                    Icons.chevron_right_rounded,
                    color: AppColors.textSecondary,
                    size: 20,
                  ),
                  onTap: () => TestAccessHelper.openPremiumSheet(user: user),
                );
              }),
              divider,
            ],
            if (isPending) ...[
              AppListTile(
                icon: const Icon(Icons.sync_rounded, size: 18),
                title: 'Refresh Payment',
                trailing: const Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.textSecondary,
                  size: 20,
                ),
                onTap: checking ? null : () => userCtrl.checkPaymentStatus(),
              ),
              divider,
            ],
            AppListTile(
              icon: Icon(
                dark ? Icons.dark_mode_rounded : Icons.light_mode_rounded,
                size: 18,
              ),
              title: 'Dark Mode',
              trailing: Transform.scale(
                scale: 0.85,
                child: Switch(
                  value: dark,
                  activeThumbColor: AppColors.primary,
                  onChanged: (value) =>
                      ThemeController.instance.toggleTheme(value),
                ),
              ),
            ),
            divider,
            Obx(() {
              final isSyncing = Get.find<SyncingController>().refreshing.value;
              return AppListTile(
                icon: const Icon(Icons.refresh_rounded, size: 18),
                title: 'Refresh',
                subtitle: 'Check for updates across all subjects',
                trailing: isSyncing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor:
                              AlwaysStoppedAnimation<Color>(AppColors.primary),
                        ),
                      )
                    : const Icon(
                        Icons.chevron_right_rounded,
                        color: AppColors.textSecondary,
                        size: 20,
                      ),
                onTap: isSyncing
                    ? null
                    : () async {
                        final ok = await Get.find<SyncingController>()
                            .syncAll(showUiLoading: true, force: true);
                        if (ok) {
                          ToastHelper.success('All content is up to date!');
                        }
                      },
              );
            }),
          ],
        ),
      );
    });
  }
}
