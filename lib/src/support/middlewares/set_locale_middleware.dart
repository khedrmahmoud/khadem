import '../../contracts/http/middleware_contract.dart';
import '../../contracts/http/response_contract.dart';
import '../../core/http/request/request.dart';
import '../../core/lang/lang.dart';

class SetLocaleMiddleware implements Middleware {
  @override
  MiddlewareHandler get handler =>
      (Request req, ResponseContract res, NextFunction next) async {
        try {
          final rawLang = req.headers.get('accept-language');
          if (rawLang != null && rawLang.trim().isNotEmpty) {
            final primary = rawLang
                .split(',')
                .first
                .split(';')
                .first
                .split('-')
                .first
                .trim()
                .toLowerCase();
            if (RegExp(r'^[a-z]{2,3}$').hasMatch(primary)) {
              Lang.setRequestLocale(primary);
            }
          }
          await next();
        } catch (e) {
          await next();
        }
      };

  @override
  String get name => 'SetLocale';

  @override
  MiddlewarePriority get priority => MiddlewarePriority.business;
}
