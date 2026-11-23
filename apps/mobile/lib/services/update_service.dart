import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:mooze_mobile/app/env.dart';
import 'package:mooze_mobile/shared/network/http_timeouts.dart';
import 'package:package_info_plus/package_info_plus.dart';

class UpdateData {
  final String currentVersion;

  UpdateData({required this.currentVersion});

  factory UpdateData.fromJson(Map<String, dynamic> json) {
    return UpdateData(currentVersion: json["current_version"]);
  }
}

class UpdateService {
  final http.Client client = http.Client();

  Future<UpdateData> getUpdateData() async {
    // `http` has no limit of its own: a stalled host would hold the check.
    final response = await client
        .get(Uri.https(Env.current.updateDataHost, "/app_version.json"))
        .timeout(httpRequestTimeout);

    if (response.statusCode != 200) {
      throw Exception(
        "Failed to get update info. Status code: ${response.statusCode}",
      );
    }

    final Map<String, dynamic> data = jsonDecode(response.body);

    return UpdateData.fromJson(data);
  }

  Future<String> getCurrentVersion() async {
    final packageInfo = await PackageInfo.fromPlatform();
    return packageInfo.version;
  }
}
