import 'package:dio/dio.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/app/env.dart';

class IpAddressDatasource {
  final Dio dio = Dio(BaseOptions(baseUrl: Env.current.ipAddressApiUrl));

  TaskEither<String, String> getIpAddress() {
    return TaskEither.tryCatch(() async {
      final response = await dio.get('/');
      if (response.statusCode == 200) {
        return response.data['ip'] as String;
      } else {
        throw Exception(
          'Falha ao obter o endereço IP: \nStatus: ${response.statusMessage}',
        );
      }
    }, (error, stackTrace) => error.toString());
  }
}
