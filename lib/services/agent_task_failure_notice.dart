String agentTaskFailureNotice({required String details, String? code}) {
  final reason = details.toLowerCase();
  if (reason.contains('failed to compile a2ui') ||
      reason.contains("'root' must be assigned a component")) {
    return '这次的结果卡片没能显示。';
  }
  if (reason.contains('请先登录') ||
      reason.contains('登录已过期') ||
      reason.contains('登录已失效')) {
    return '登录已失效，重新登录后就可以再试。';
  }
  if (code == 'task_timeout' ||
      reason.contains('timeout') ||
      reason.contains('超时')) {
    return '等了太久还没收到结果。稍后重新打开会话看看。';
  }
  if (code == 'task_network_error' ||
      reason.contains('socketexception') ||
      reason.contains('clientexception') ||
      reason.contains('failed host lookup') ||
      reason.contains('无法连接')) {
    return '这次没能连上服务。请检查网络，稍后再试。';
  }
  if (code?.endsWith('_rate_limited') == true ||
      reason.contains('http 429') ||
      reason.contains('限流')) {
    return '服务现在比较忙，请稍后再试。';
  }
  if (code?.startsWith('ark_') == true ||
      code?.startsWith('image_generation_') == true) {
    return '这次没能生成图片，请稍后再试。';
  }
  if (reason.contains('没有返回可用内容') || reason.contains('没有返回可恢复的结果')) {
    return '这次没有收到结果，请重试。';
  }
  return '这次任务没有完成，请稍后再试。';
}
