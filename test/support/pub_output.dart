/// What `dart pub get` prints to stderr in a project jaspr_cli
/// 0.24.0-beta.2 creates with multi-page routing, whose jaspr_router pin
/// lags behind its jaspr.
const pubGetFailure = '''
Because jaspr_router >=0.8.2 <0.10.0-beta.0 depends on jaspr ^0.23.0 and demo depends on jaspr ^0.24.0-beta.2, jaspr_router >=0.8.2 <0.10.0-beta.0 is forbidden.
So, because demo depends on jaspr_router ^0.9.0, version solving failed.


You can try the following suggestion to make the pubspec resolve:
* Try upgrading your constraint on jaspr_router: dart pub add jaspr_router:^0.10.0-beta.2
''';
