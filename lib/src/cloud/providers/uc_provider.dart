// UC 网盘：继承 QuarkUcBase，仅声明品牌与扫码常量（接口与夸克同构）。

import 'quark_uc_base.dart';

/// UC 网盘 Provider（继承 QuarkUcBase，扫码登录）。
class UcProvider extends QuarkUcBase {
  const UcProvider();

  @override
  String get id => 'uc';

  @override
  String get displayName => 'UC网盘';

  @override
  String get apiHost => 'pc-api.uc.cn';

  @override
  String get webHost => 'drive.uc.cn';

  @override
  // 2026-10-16 起 ucpro 通道收紧拒 Web Cookie（401 guest，PC 实测），
  // UC 切 UCBrowser 通道（对 Web Cookie 宽容，OpenList 同款）。
  String get pr => 'UCBrowser';

  @override
  String get uaBrand => 'uc-cloud-drive';

  @override
  String get casHost => 'api.open.uc.cn';

  @override
  String get qrContentTemplate =>
      'https://broccoli.uc.cn/apps/ZY5qIZiK/routes/1hbcQwLhH'
      '?uc_param_str=dsdnfrpfbivesscpgimibtbmnijblauputogpintnwktprchmt'
      '&uc_biz_str=S%3Acustom%7CC%3Atitlebar_hover_2'
      '&token={token}&client_id=381&ssb=weblogin';
}
