class ApiConfig {
  ApiConfig._();

  static const String capabilitiesBaseUrl = String.fromEnvironment(
    'CAPABILITIES_BASE_URL',
    defaultValue: 'https://pi.xiaoqiapp.cn/v1',
  );
  static const String baseUrl = '$capabilitiesBaseUrl/chat/completions';
  static const String webFetchEndpoint = '$capabilitiesBaseUrl/web/fetch';

  static const int connectTimeout = 10;
  // Covers long model responses and mobile-network latency.
  static const int readTimeout = 120;
  static const int maxContentLength = 4000;
  static const int dailyAiLimit = 999;
}
