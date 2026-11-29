import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:file_picker/file_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  runApp(const DltReportApp());
}

class DltReportApp extends StatelessWidget {
  const DltReportApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'DLT 카톡 보고서 생성기',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1E3A8A)),
        useMaterial3: true,
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
          isDense: true,
          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        ),
      ),
      home: const ReportHomeScreen(),
    );
  }
}

// ==========================================
// 1. 유틸리티 및 수학/파싱 엔진
// ==========================================
class ReportUtils {
  /// 소수점 셋째 자리 버림 (예: 134.719 -> "134.71")
  static String truncate2(double value) {
    // 부동소수점 오차 보정 후 버림
    double shifted = double.parse((value * 100).toStringAsFixed(6));
    double truncated = shifted.truncateToDouble() / 100.0;
    return truncated.toStringAsFixed(2);
  }

  /// psi -> kgf/cm2 변환 (소수점 셋째 자리 버림)
  static String psiToKgf(double psi) {
    double kgf = psi * 0.070306957964;
    return truncate2(kgf);
  }

  /// 문자열에서 double 안전 추출
  static double parseDouble(String text) {
    return double.tryParse(text.trim()) ?? 0.0;
  }

  /// yy년 MM월 dd일 HH시 mm분 포맷 변환
  static String formatKoreanDateTime(DateTime dt) {
    String yy = (dt.year % 100).toString().padLeft(2, '0');
    String mm = dt.month.toString().padLeft(2, '0');
    String dd = dt.day.toString().padLeft(2, '0');
    String hh = dt.hour.toString().padLeft(2, '0');
    String min = dt.minute.toString().padLeft(2, '0');
    return '$yy년 $mm월 $dd일 $hh시 $min분';
  }
}

/// 작업일보 파싱 데이터 모델
class DailyWorkItem {
  final String manager;      // 보고담당자
  final String company;      // 업체명 (예: 중원)
  final String dltNo;        // DLT번호 (예: 223)
  final String location;     // 위치 (예: CUB 1F X21 Y05)
  final String process;      // 공정명 (예: PCW)
  final List<String> detailLines; // 작업보고용 상세 라인명
  final String summaryLine;  // 시작/종료/로그보고용 요약 라인명

  DailyWorkItem({
    required this.manager,
    required this.company,
    required this.dltNo,
    required this.location,
    required this.process,
    required this.detailLines,
    required this.summaryLine,
  });
}

class DailyReportParser {
  /// 작업일보 텍스트에서 담당자별 정보 추출
  static List<DailyWorkItem> parse(String rawText) {
    List<DailyWorkItem> items = [];
    final lines = rawText.split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();

    for (String line in lines) {
      // 구분자(|, /, 탭, 쉼표) 지원 및 키:값 형태 모두 유연하게 파싱
      // 예1: 홍길동 | 중원 | 223 | CUB 1F X21 Y05 | PCW | PCW20-R-ID2B--2D-A, PCW20-R-ID2B-2C-A | PCW20'R-2D
      // 예2: 담당자:홍길동 / 업체:중원(223) / 위치:CUB 1F X21 Y05 / 공정:PCW / 라인:PCW20'R-2D
      if (line.contains('|') || line.contains('/')) {
        String sep = line.contains('|') ? '|' : '/';
        var parts = line.split(sep).map((e) => e.trim()).toList();
        if (parts.length >= 6) {
          String manager = parts[0].replaceAll(RegExp(r'^(담당자|보고자)\s*[:：]\s*'), '');
          String compRaw = parts[1].replaceAll(RegExp(r'^(업체|업체명)\s*[:：]\s*'), '');
          String dltNo = parts[2].replaceAll(RegExp(r'^(DLT|DLT번호)\s*[:：-]?\s*'), '');
          
          // 업체(223) 형태로 합쳐져 있는 경우 분리
          final compMatch = RegExp(r'^(.+?)\((\d+)\)$').firstMatch(compRaw);
          if (compMatch != null) {
            compRaw = compMatch.group(1)!.trim();
            if (dltNo.isEmpty) dltNo = compMatch.group(2)!.trim();
          }

          String location = parts[3].replaceAll(RegExp(r'^(위치)\s*[:：]\s*'), '');
          String process = parts[4].replaceAll(RegExp(r'^(공정|공정명)\s*[:：]\s*'), '');
          List<String> detailLines = parts[5]
              .replaceAll(RegExp(r'^(라인|라인명)\s*[:：]\s*'), '')
              .split(',')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList();
          String summaryLine = parts.length >= 7
              ? parts[6].trim()
              : (detailLines.isNotEmpty ? detailLines.first : '');

          items.add(DailyWorkItem(
            manager: manager,
            company: compRaw,
            dltNo: dltNo,
            location: location,
            process: process,
            detailLines: detailLines,
            summaryLine: summaryLine,
          ));
        }
      }
    }
    return items;
  }
}

// ==========================================
// 2. 로그데이터 행 모델
// ==========================================
class PressureLogRow {
  TextEditingController timeCtrl;
  TextEditingController pressureCtrl;
  TextEditingController noteCtrl;

  PressureLogRow({String time = '', String pressure = '', String note = ''})
      : timeCtrl = TextEditingController(text: time),
        pressureCtrl = TextEditingController(text: pressure),
        noteCtrl = TextEditingController(text: note);
}

class TempLogRow {
  TextEditingController timeCtrl;
  TextEditingController tempCtrl;

  TempLogRow({String time = '', String temp = ''})
      : timeCtrl = TextEditingController(text: time),
        tempCtrl = TextEditingController(text: temp);
}

// ==========================================
// 3. 메인 화면 및 상태 관리
// ==========================================
class ReportHomeScreen extends StatefulWidget {
  const ReportHomeScreen({super.key});

  @override
  State<ReportHomeScreen> createState() => _ReportHomeScreenState();
}

class _ReportHomeScreenState extends State<ReportHomeScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;

  // 지정 저장 폴더 경로
  String? _saveFolderPath;

  // 작업일보 데이터 및 담당자 필터
  String _rawDailyReport = '';
  List<DailyWorkItem> _parsedWorkItems = [];
  final TextEditingController _managerSearchCtrl = TextEditingController();
  List<DailyWorkItem> _matchedItems = [];
  int _selectedMatchIndex = 0;

  // 공통 연동 컨트롤러
  final TextEditingController _companyCtrl = TextEditingController(text: '중원');
  final TextEditingController _dltNoCtrl = TextEditingController(text: '223');
  final TextEditingController _locationCtrl = TextEditingController(text: 'CUB 1F X21 Y05');
  final TextEditingController _processCtrl = TextEditingController(text: 'PCW');
  final TextEditingController _summaryLineCtrl = TextEditingController(text: "PCW20'R-2D");

  // [탭 1] 작업보고 전용 컨트롤러
  List<TextEditingController> _workDetailLineCtrls = [
    TextEditingController(text: 'PCW20-R-ID2B--2D-A'),
    TextEditingController(text: 'PCW20-R-ID2B-2C-A'),
  ];
  final TextEditingController _workContentCtrl = TextEditingController(
    text: '중원 관리자 오늘 13:00 자체 Test 진행 요청. 관리자님 직접 통화 요망.',
  );

  // [탭 2 & 3] 시작보고 & 종료보고 연동 컨트롤러
  final TextEditingController _testTypeCtrl = TextEditingController(text: '자체 1차 Test');
  final TextEditingController _startPsiCtrl = TextEditingController(text: '134.71');
  DateTime _startDate = DateTime.now();
  final TextEditingController _startHourCtrl = TextEditingController(text: '13');
  final TextEditingController _startMinCtrl = TextEditingController(text: '40');
  final TextEditingController _durationMinCtrl = TextEditingController(text: '30');

  // [탭 3] 종료보고 전용 컨트롤러
  final TextEditingController _endPsiCtrl = TextEditingController(text: '134.83');
  String _testResult = 'PASS';

  // [탭 4] 로그데이터보고 전용 컨트롤러
  final TextEditingController _ptNoCtrl = TextEditingController(text: '05');
  final TextEditingController _priorLogPasteCtrl = TextEditingController();
  final TextEditingController _commentCtrl = TextEditingController(text: '안정화 중');
  List<PressureLogRow> _pressureLogs = [
    PressureLogRow(time: '13:00', pressure: '134.69', note: '승압완료'),
    PressureLogRow(time: '13:05', pressure: '134.69'),
  ];
  List<TempLogRow> _tempLogs = [
    TempLogRow(time: '13:00', temp: '16.0'),
    TempLogRow(time: '13:30', temp: '16.0'),
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _loadSavedPreferences();

    // 실시간 UI 갱신 리스너 등록
    for (var ctrl in [
      _companyCtrl,
      _dltNoCtrl,
      _locationCtrl,
      _processCtrl,
      _summaryLineCtrl,
      _workContentCtrl,
      _testTypeCtrl,
      _startPsiCtrl,
      _startHourCtrl,
      _startMinCtrl,
      _durationMinCtrl,
      _endPsiCtrl,
      _ptNoCtrl,
      _commentCtrl,
    ]) {
      ctrl.addListener(() => setState(() {}));
    }
  }

  Future<void> _loadSavedPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _saveFolderPath = prefs.getString('save_folder_path');
      _rawDailyReport = prefs.getString('daily_report_raw') ?? '';
      if (_rawDailyReport.isNotEmpty) {
        _parsedWorkItems = DailyReportParser.parse(_rawDailyReport);
      }
    });
  }

  Future<void> _pickSaveFolder() async {
    String? selectedDirectory = await FilePicker.platform.getDirectoryPath(
      dialogTitle: '보고서를 저장할 내부저장소 폴더 선택',
    );
    if (selectedDirectory != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('save_folder_path', selectedDirectory);
      setState(() {
        _saveFolderPath = selectedDirectory;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('저장 폴더 지정 완료: $selectedDirectory')),
        );
      }
    }
  }

  /// 작업일보 등록 다이얼로그
  void _openDailyReportDialog() {
    final tempCtrl = TextEditingController(text: _rawDailyReport);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('당일 작업일보 등록'),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '형식: 담당자 | 업체 | DLT번호 | 위치 | 공정명 | 상세라인(쉼표구분) | 요약라인',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: tempCtrl,
                maxLines: 8,
                decoration: const InputDecoration(
                  hintText: "홍길동 | 중원 | 223 | CUB 1F X21 Y05 | PCW | PCW20-R-ID2B--2D-A, PCW20-R-ID2B-2C-A | PCW20'R-2D",
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              tempCtrl.text =
                  "홍길동 | 중원 | 223 | CUB 1F X21 Y05 | PCW | PCW20-R-ID2B--2D-A, PCW20-R-ID2B-2C-A | PCW20'R-2D\n"
                  "김철수 | 한빛 | 105 | FAB 2F A03 B12 | CDA | CDA10-L-01A | CDA10'L-01";
            },
            child: const Text('샘플 넣기'),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('취소')),
          ElevatedButton(
            onPressed: () async {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString('daily_report_raw', tempCtrl.text);
              setState(() {
                _rawDailyReport = tempCtrl.text;
                _parsedWorkItems = DailyReportParser.parse(_rawDailyReport);
              });
              _applyManagerFilter(_managerSearchCtrl.text);
              if (mounted) Navigator.pop(ctx);
            },
            child: const Text('저장 및 적용'),
          ),
        ],
      ),
    );
  }

  /// 보고담당자 이름 검색 및 공통 필드 일괄 자동 입력
  void _applyManagerFilter(String name) {
    final query = name.trim();
    if (query.isEmpty) {
      setState(() => _matchedItems = []);
      return;
    }
    final matches = _parsedWorkItems
        .where((item) => item.manager.contains(query))
        .toList();
    setState(() {
      _matchedItems = matches;
      _selectedMatchIndex = 0;
    });
    if (matches.isNotEmpty) {
      _bindWorkItemToFields(matches.first);
    }
  }

  void _bindWorkItemToFields(DailyWorkItem item) {
    setState(() {
      _companyCtrl.text = item.company;
      _dltNoCtrl.text = item.dltNo;
      _locationCtrl.text = item.location;
      _processCtrl.text = item.process;
      _summaryLineCtrl.text = item.summaryLine;

      for (var c in _workDetailLineCtrls) {
        c.dispose();
      }
      _workDetailLineCtrls = item.detailLines.isNotEmpty
          ? item.detailLines.map((l) => TextEditingController(text: l)).toList()
          : [TextEditingController()];
    });
  }

  // ==========================================
  // 4. 보고서 4종 원본 형태 불변 텍스트 생성기
  // ==========================================

  /// [양식 1] 작업보고 텍스트 생성
  String _buildWorkReportText() {
    final validLines = _workDetailLineCtrls
        .map((c) => c.text.trim())
        .where((t) => t.isNotEmpty)
        .toList();

    String lineBlock = '';
    if (validLines.isEmpty) {
      lineBlock = '라인명 : ';
    } else {
      lineBlock = '라인명 : ${validLines.first}';
      for (int i = 1; i < validLines.length; i++) {
        // '라인명 : ' 길이에 맞춘 공백 정렬 (원본 이미지 형태 유지)
        lineBlock += '\n             ${validLines[i]}';
      }
    }

    return '업체(DLT번호) : ${_companyCtrl.text.trim()}(${_dltNoCtrl.text.trim()})\n'
        '위치 : ${_locationCtrl.text.trim()}\n'
        '공정명 : ${_processCtrl.text.trim()}\n'
        '$lineBlock\n'
        '\n'
        '작업내용 : ${_workContentCtrl.text.trim()}';
  }

  DateTime _getStartDateTime() {
    int h = int.tryParse(_startHourCtrl.text.trim()) ?? 0;
    int m = int.tryParse(_startMinCtrl.text.trim()) ?? 0;
    return DateTime(_startDate.year, _startDate.month, _startDate.day, h, m);
  }

  /// [양식 2] 시작보고 텍스트 생성
  String _buildStartReportText() {
    double startPsiRaw = ReportUtils.parseDouble(_startPsiCtrl.text);
    String startPsiStr = ReportUtils.truncate2(startPsiRaw);
    String startKgfStr = ReportUtils.psiToKgf(ReportUtils.parseDouble(startPsiStr));

    DateTime startDt = _getStartDateTime();
    String startDtStr = ReportUtils.formatKoreanDateTime(startDt);
    String durStr = _durationMinCtrl.text.trim();

    return 'DLT Leak Test (${_testTypeCtrl.text.trim()})\n'
        '\n'
        '        -시작 보고-\n'
        '\n'
        '공 정 명 : ${_processCtrl.text.trim()}\n'
        '\n'
        '위    치 : ${_locationCtrl.text.trim()}\n'
        '\n'
        'DLT-${_dltNoCtrl.text.trim()}\n'
        '\n'
        '라 인 명 : ${_summaryLineCtrl.text.trim()}\n'
        '시작 압력 : ${startKgfStr}kgf/cm2 (${startPsiStr}psi)\n'
        '시작 시간 : $startDtStr\n'
        '검사 시간 : ${durStr}분';
  }

  /// [양식 3] 종료보고 텍스트 생성
  String _buildEndReportText() {
    double startPsiVal = double.parse(ReportUtils.truncate2(ReportUtils.parseDouble(_startPsiCtrl.text)));
    double startKgfVal = double.parse(ReportUtils.psiToKgf(startPsiVal));

    double endPsiVal = double.parse(ReportUtils.truncate2(ReportUtils.parseDouble(_endPsiCtrl.text)));
    double endKgfVal = double.parse(ReportUtils.psiToKgf(endPsiVal));

    double diffPsi = double.parse((endPsiVal - startPsiVal).toStringAsFixed(4));
    double diffKgf = double.parse((endKgfVal - startKgfVal).toStringAsFixed(4));

    String diffPsiSign = diffPsi >= 0 ? '+' : '-';
    String diffPsiStr = '$diffPsiSign${ReportUtils.truncate2(diffPsi.abs())}';

    String diffKgfSign = diffKgf < 0 ? '-' : '';
    String diffKgfStr = '$diffKgfSign${ReportUtils.truncate2(diffKgf.abs())}';

    DateTime startDt = _getStartDateTime();
    int durMin = int.tryParse(_durationMinCtrl.text.trim()) ?? 0;
    DateTime endDt = startDt.add(Duration(minutes: durMin));

    return 'DLT Leak Test (${_testTypeCtrl.text.trim()})\n'
        '\n'
        '        -종료 보고-\n'
        '\n'
        '공정명 : ${_processCtrl.text.trim()}\n'
        '\n'
        '위    치 : ${_locationCtrl.text.trim()}\n'
        '\n'
        'DLT-${_dltNoCtrl.text.trim()}\n'
        '\n'
        '라 인 명 : ${_summaryLineCtrl.text.trim()} ($_testResult)\n'
        '시작 압력 : ${startKgfVal.toStringAsFixed(2)}kgf/cm2 (${startPsiVal.toStringAsFixed(2)}psi)\n'
        '종료 압력 : ${endKgfVal.toStringAsFixed(2)}kgf/cm2 (${endPsiVal.toStringAsFixed(2)}psi)\n'
        '압력 변화 : ${diffKgfStr}kgf/cm2 (${diffPsiStr}psi)\n'
        '시작 시간 : ${ReportUtils.formatKoreanDateTime(startDt)}\n'
        '종료 시간 : ${ReportUtils.formatKoreanDateTime(endDt)}\n'
        '검사 시간 : ${durMin}분';
  }

  /// [양식 4] 로그데이터보고 텍스트 생성
  String _buildLogReportText() {
    List<String> pLines = [];
    double? prevPressure;

    for (var row in _pressureLogs) {
      String t = row.timeCtrl.text.trim();
      String pRaw = row.pressureCtrl.text.trim();
      String note = row.noteCtrl.text.trim();
      if (t.isEmpty && pRaw.isEmpty) continue;

      double? currentP = double.tryParse(pRaw);
      String pFormatted = currentP != null ? ReportUtils.truncate2(currentP) : pRaw;
      double? truncatedP = currentP != null ? double.parse(pFormatted) : null;

      String diffSuffix = '';
      if (prevPressure != null && truncatedP != null) {
        double diff = double.parse((truncatedP - prevPressure).toStringAsFixed(4));
        if (diff != 0.0) {
          String sign = diff > 0 ? '+' : '-';
          diffSuffix = ' ($sign${ReportUtils.truncate2(diff.abs())})';
        }
      }
      if (truncatedP != null) {
        prevPressure = truncatedP;
      }

      String line = '$t $pFormatted$diffSuffix';
      if (note.isNotEmpty) {
        line += ' $note';
      }
      pLines.add(line);
    }

    List<String> tLines = [];
    for (var row in _tempLogs) {
      String t = row.timeCtrl.text.trim();
      String temp = row.tempCtrl.text.trim().replaceAll('°C', '');
      if (t.isEmpty && temp.isEmpty) continue;
      tLines.add('$t ${temp}°C');
    }

    return 'DLT번호 : ${_dltNoCtrl.text.trim()}\n'
        '\n'
        '위치 : ${_locationCtrl.text.trim()}\n'
        '\n'
        '시간 / 압력 / PT${_ptNoCtrl.text.trim()}\n'
        '\n'
        '라인명 : ${_summaryLineCtrl.text.trim()}\n'
        '\n'
        '${pLines.join('\n')}\n'
        '\n'
        'COMMENT\n'
        '${_commentCtrl.text.trim()}\n'
        '\n'
        '시간 / 외부온도\n'
        '\n'
        '${tLines.join('\n')}';
  }

  /// 사전보고 로그 텍스트 파싱 및 다음 시간 입력란 자동 생성
  void _parsePriorLogText() {
    final text = _priorLogPasteCtrl.text.trim();
    if (text.isEmpty) return;

    final lines = text.split('\n').map((e) => e.trim()).toList();
    List<PressureLogRow> loadedPressure = [];
    List<TempLogRow> loadedTemp = [];
    bool inTempSection = false;
    bool inCommentSection = false;
    List<String> commentLines = [];

    for (String line in lines) {
      if (line.isEmpty) continue;

      if (line.startsWith('DLT번호')) {
        _dltNoCtrl.text = line.split(':').last.trim();
      } else if (line.startsWith('위치')) {
        _locationCtrl.text = line.split(':').last.trim();
      } else if (line.contains('PT')) {
        final m = RegExp(r'PT(\w+)').firstMatch(line);
        if (m != null) _ptNoCtrl.text = m.group(1)!;
      } else if (line.startsWith('라인명')) {
        _summaryLineCtrl.text = line.split(':').last.trim();
      } else if (line == 'COMMENT') {
        inCommentSection = true;
        inTempSection = false;
      } else if (line.startsWith('시간 / 외부온도')) {
        inTempSection = true;
        inCommentSection = false;
      } else if (inCommentSection) {
        commentLines.add(line);
      } else if (inTempSection) {
        // 예: 13:00 16.0°C
        final m = RegExp(r'^(\d{1,2}:\d{2})\s+([0-9.-]+)').firstMatch(line);
        if (m != null) {
          loadedTemp.add(TempLogRow(time: m.group(1)!, temp: m.group(2)!));
        }
      } else {
        // 압력 행 파싱: 13:05 134.71 (+0.02) 승압완료
        final m = RegExp(r'^(\d{1,2}:\d{2})\s+([0-9.]+)(?:\s*\([+-]?[0-9.]+\))?(?:\s+(.*))?$')
            .firstMatch(line);
        if (m != null) {
          loadedPressure.add(PressureLogRow(
            time: m.group(1)!,
            pressure: m.group(2)!,
            note: m.group(3)?.trim() ?? '',
          ));
        }
      }
    }

    setState(() {
      if (commentLines.isNotEmpty) {
        _commentCtrl.text = commentLines.join('\n');
      }
      if (loadedPressure.isNotEmpty) {
        // 다음 시간(+5분) 행 자동 추가
        String nextTime = _addMinutesToTimeStr(loadedPressure.last.timeCtrl.text, 5);
        loadedPressure.add(PressureLogRow(time: nextTime, pressure: ''));
        _pressureLogs = loadedPressure;
      }
      if (loadedTemp.isNotEmpty) {
        _tempLogs = loadedTemp;
      }
    });

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('사전보고 불러오기 완료! 다음 시간 압력을 입력하세요.')),
    );
  }

  String _addMinutesToTimeStr(String hhmm, int addMin) {
    final parts = hhmm.split(':');
    if (parts.length != 2) return '';
    int h = int.tryParse(parts[0]) ?? 0;
    int m = int.tryParse(parts[1]) ?? 0;
    final dt = DateTime(2026, 1, 1, h, m).add(Duration(minutes: addMin));
    return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  /// 지정 폴더에 저장 + 클립보드 자동 복사 실행
  Future<void> _saveAndCopyReport(String reportType, String content) async {
    // 1. 클립보드 복사
    await Clipboard.setData(ClipboardData(text: content));

    // 2. 지정 폴더에 .txt 파일 저장
    String saveMsg = '클립보드에 복사되었습니다. (카톡에 바로 붙여넣기 가능)';
    if (_saveFolderPath != null && _saveFolderPath!.isNotEmpty) {
      try {
        String datePrefix = DateFormat('yyMMdd_HHmm').format(DateTime.now());
        String dlt = _dltNoCtrl.text.trim().isEmpty ? '000' : _dltNoCtrl.text.trim();
        String fileName = '${datePrefix}_DLT${dlt}_$reportType.txt';
        final file = File('$_saveFolderPath/$fileName');
        await file.writeAsString(content);
        saveMsg = '저장 및 클립보드 복사 완료!\n파일: $fileName';
      } catch (e) {
        saveMsg = '클립보드 복사 완료 (폴더 저장 오류: 권한을 확인하세요)';
      }
    } else {
      saveMsg = '클립보드 복사 완료! (상단 폴더 아이콘으로 저장 폴더를 지정하세요)';
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(saveMsg),
          duration: const Duration(seconds: 3),
          backgroundColor: const Color(0xFF1E3A8A),
        ),
      );
    }
  }

  // ==========================================
  // 5. UI 빌드 영역
  // ==========================================
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('DLT 현장 카톡 보고서', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        backgroundColor: const Color(0xFF1E3A8A),
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.assignment_add),
            tooltip: '작업일보 등록',
            onPressed: _openDailyReportDialog,
          ),
          IconButton(
            icon: Icon(
              Icons.folder_open,
              color: _saveFolderPath == null ? Colors.amberAccent : Colors.lightGreenAccent,
            ),
            tooltip: '저장 폴더 지정',
            onPressed: _pickSaveFolder,
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          labelColor: Colors.amberAccent,
          unselectedLabelColor: Colors.white70,
          indicatorColor: Colors.amberAccent,
          tabs: const [
            Tab(text: '1.작업보고'),
            Tab(text: '2.시작보고'),
            Tab(text: '3.종료보고'),
            Tab(text: '4.로그보고'),
          ],
        ),
      ),
      body: Column(
        children: [
          // 상단 고정: 작업일보 담당자 검색 및 공통 정보 연동 바
          _buildCommonHeaderPanel(),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildWorkReportTab(),
                _buildStartReportTab(),
                _buildEndReportTab(),
                _buildLogReportTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCommonHeaderPanel() {
    return Container(
      color: Colors.blueGrey.shade50,
      padding: const EdgeInsets.all(10),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _managerSearchCtrl,
                  onChanged: _applyManagerFilter,
                  decoration: InputDecoration(
                    labelText: '보고담당자 이름 입력 (자동연동)',
                    prefixIcon: const Icon(Icons.person_search, size: 20),
                    filled: true,
                    fillColor: Colors.white,
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.edit_note),
                      onPressed: _openDailyReportDialog,
                      tooltip: '작업일보 입력/수정',
                    ),
                  ),
                ),
              ),
              if (_matchedItems.length > 1) ...[
                const SizedBox(width: 8),
                DropdownButton<int>(
                  value: _selectedMatchIndex,
                  items: List.generate(
                    _matchedItems.length,
                    (idx) => DropdownMenuItem(
                      value: idx,
                      child: Text('DLT-${_matchedItems[idx].dltNo}'),
                    ),
                  ),
                  onChanged: (val) {
                    if (val != null) {
                      setState(() => _selectedMatchIndex = val);
                      _bindWorkItemToFields(_matchedItems[val]);
                    }
                  },
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: _miniField('업체명', _companyCtrl)),
              const SizedBox(width: 6),
              Expanded(child: _miniField('DLT번호', _dltNoCtrl)),
              const SizedBox(width: 6),
              Expanded(child: _miniField('공정명', _processCtrl)),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(flex: 3, child: _miniField('위치', _locationCtrl)),
              const SizedBox(width: 6),
              Expanded(flex: 2, child: _miniField('요약 라인명', _summaryLineCtrl)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _miniField(String label, TextEditingController ctrl) {
    return TextField(
      controller: ctrl,
      style: const TextStyle(fontSize: 13),
      decoration: InputDecoration(
        labelText: label,
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      ),
    );
  }

  // [탭 1] 작업보고 UI
  Widget _buildWorkReportTab() {
    final preview = _buildWorkReportText();
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('상세 라인명 (작업보고용)', style: TextStyle(fontWeight: FontWeight.bold)),
              TextButton.icon(
                onPressed: () {
                  setState(() {
                    final c = TextEditingController();
                    c.addListener(() => setState(() {}));
                    _workDetailLineCtrls.add(c);
                  });
                },
                icon: const Icon(Icons.add, size: 18),
                label: const Text('라인 추가'),
              ),
            ],
          ),
          ...List.generate(_workDetailLineCtrls.length, (i) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _workDetailLineCtrls[i],
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(labelText: '라인 ${i + 1}'),
                    ),
                  ),
                  if (_workDetailLineCtrls.length > 1)
                    IconButton(
                      icon: const Icon(Icons.remove_circle_outline, color: Colors.red),
                      onPressed: () {
                        setState(() {
                          _workDetailLineCtrls[i].dispose();
                          _workDetailLineCtrls.removeAt(i);
                        });
                      },
                    ),
                ],
              ),
            );
          }),
          const SizedBox(height: 10),
          TextField(
            controller: _workContentCtrl,
            maxLines: 3,
            decoration: const InputDecoration(labelText: '작업내용 (직접 입력)'),
          ),
          const SizedBox(height: 16),
          _buildPreviewAndCopyCard('작업보고', preview),
        ],
      ),
    );
  }

  // [탭 2] 시작보고 UI
  Widget _buildStartReportTab() {
    final preview = _buildStartReportText();
    double psiVal = ReportUtils.parseDouble(_startPsiCtrl.text);
    String kgfConverted = ReportUtils.psiToKgf(ReportUtils.parseDouble(ReportUtils.truncate2(psiVal)));

    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _testTypeCtrl,
            decoration: const InputDecoration(labelText: '테스트 구분 (예: 자체 1차 Test)'),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _startPsiCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: '시작 압력 (psi 직접입력)',
                    suffixText: 'psi',
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade200,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    '자동변환: ${kgfConverted}kgf/cm2',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.calendar_today, size: 16),
                  label: Text(DateFormat('yy년 MM월 dd일').format(_startDate)),
                  onPressed: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: _startDate,
                      firstDate: DateTime(2024),
                      lastDate: DateTime(2030),
                    );
                    if (picked != null) setState(() => _startDate = picked);
                  },
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _startHourCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '시(HH)'),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _startMinCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '분(mm)'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _durationMinCtrl,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: '검사 시간 (분 단위 수동입력)',
              suffixText: '분',
            ),
          ),
          const SizedBox(height: 16),
          _buildPreviewAndCopyCard('시작보고', preview),
        ],
      ),
    );
  }

  // [탭 3] 종료보고 UI
  Widget _buildEndReportTab() {
    final preview = _buildEndReportText();
    double endPsiVal = ReportUtils.parseDouble(_endPsiCtrl.text);
    String endKgfConverted = ReportUtils.psiToKgf(ReportUtils.parseDouble(ReportUtils.truncate2(endPsiVal)));

    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '※ 공정명, 위치, DLT번호, 라인명, 시작압력, 시작시간, 검사시간은 시작보고에서 자동 연동됩니다.',
            style: TextStyle(fontSize: 12, color: Colors.blueGrey),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _endPsiCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: '종료 압력 (psi 수동입력)',
                    suffixText: 'psi',
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade200,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    '자동변환: ${endKgfConverted}kgf/cm2',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const Text('판정 결과:  ', style: TextStyle(fontWeight: FontWeight.bold)),
              ChoiceChip(
                label: const Text('PASS'),
                selected: _testResult == 'PASS',
                onSelected: (_) => setState(() => _testResult = 'PASS'),
              ),
              const SizedBox(width: 8),
              ChoiceChip(
                label: const Text('FAIL'),
                selected: _testResult == 'FAIL',
                onSelected: (_) => setState(() => _testResult = 'FAIL'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _buildPreviewAndCopyCard('종료보고', preview),
        ],
      ),
    );
  }

  // [탭 4] 로그데이터보고 UI
  Widget _buildLogReportTab() {
    final preview = _buildLogReportText();
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 사전보고 이어쓰기 영역
          ExpansionTile(
            title: const Text('사전보고 텍스트 이어쓰기 (클릭)', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
            tilePadding: EdgeInsets.zero,
            children: [
              TextField(
                controller: _priorLogPasteCtrl,
                maxLines: 5,
                decoration: const InputDecoration(
                  hintText: '이전 카톡 로그보고 내용을 붙여넣고 [불러오기]를 누르세요.',
                ),
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: ElevatedButton.icon(
                  onPressed: _parsePriorLogText,
                  icon: const Icon(Icons.input, size: 18),
                  label: const Text('불러오기 및 다음 시간 생성'),
                ),
              ),
            ],
          ),
          const Divider(),
          Row(
            children: [
              SizedBox(
                width: 110,
                child: TextField(
                  controller: _ptNoCtrl,
                  decoration: const InputDecoration(labelText: 'PT 번호 (예: 05)'),
                ),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: () {
                  setState(() {
                    String nextTime = _pressureLogs.isNotEmpty
                        ? _addMinutesToTimeStr(_pressureLogs.last.timeCtrl.text, 5)
                        : '13:00';
                    _pressureLogs.add(PressureLogRow(time: nextTime));
                  });
                },
                icon: const Icon(Icons.add),
                label: const Text('압력 행 추가'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ...List.generate(_pressureLogs.length, (i) {
            final row = _pressureLogs[i];
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  SizedBox(
                    width: 75,
                    child: TextField(
                      controller: row.timeCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(labelText: '시간'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: row.pressureCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(labelText: '압력(psi)'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: row.noteCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(labelText: '비고(승압완료 등)'),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
                    onPressed: () => setState(() => _pressureLogs.removeAt(i)),
                  ),
                ],
              ),
            );
          }),
          const SizedBox(height: 8),
          TextField(
            controller: _commentCtrl,
            maxLines: 2,
            decoration: const InputDecoration(labelText: 'COMMENT'),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('시간 / 외부온도', style: TextStyle(fontWeight: FontWeight.bold)),
              TextButton.icon(
                onPressed: () {
                  setState(() {
                    String nextTime = _tempLogs.isNotEmpty
                        ? _addMinutesToTimeStr(_tempLogs.last.timeCtrl.text, 30)
                        : '13:00';
                    _tempLogs.add(TempLogRow(time: nextTime));
                  });
                },
                icon: const Icon(Icons.add),
                label: const Text('온도 행 추가'),
              ),
            ],
          ),
          ...List.generate(_tempLogs.length, (i) {
            final row = _tempLogs[i];
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  SizedBox(
                    width: 85,
                    child: TextField(
                      controller: row.timeCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(labelText: '시간'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: row.tempCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(labelText: '외부온도', suffixText: '°C'),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
                    onPressed: () => setState(() => _tempLogs.removeAt(i)),
                  ),
                ],
              ),
            );
          }),
          const SizedBox(height: 16),
          _buildPreviewAndCopyCard('로그데이터보고', preview),
        ],
      ),
    );
  }

  /// 공통: 카카오톡 미리보기 카드 및 [지정폴더 저장 + 클립보드 자동복사] 버튼
  Widget _buildPreviewAndCopyCard(String reportType, String content) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('카카오톡 전송 미리보기 (원본 양식 고정)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
        const SizedBox(height: 6),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFFFE812), // 카카오톡 말풍선 컬러
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.amber.shade700),
          ),
          child: SelectableText(
            content,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 14,
              color: Colors.black,
              height: 1.35,
            ),
          ),
        ),
        const SizedBox(height: 12),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF1E3A8A),
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 14),
          ),
          onPressed: () => _saveAndCopyReport(reportType, content),
          icon: const Icon(Icons.copy_all),
          label: const Text(
            '지정폴더 저장 및 클립보드 복사',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}
