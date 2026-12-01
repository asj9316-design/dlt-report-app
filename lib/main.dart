import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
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

class ReportUtils {
  static String truncate2(double value) {
    double shifted = double.parse((value * 100).toStringAsFixed(6));
    double truncated = shifted.truncateToDouble() / 100.0;
    return truncated.toStringAsFixed(2);
  }

  static String psiToKgf(double psi) {
    double kgf = psi * 0.070306957964;
    return truncate2(kgf);
  }

  static double parseDouble(String text) {
    return double.tryParse(text.trim()) ?? 0.0;
  }

  static String formatKoreanDateTime(DateTime dt) {
    String yy = (dt.year % 100).toString().padLeft(2, '0');
    String mm = dt.month.toString().padLeft(2, '0');
    String dd = dt.day.toString().padLeft(2, '0');
    String hh = dt.hour.toString().padLeft(2, '0');
    String min = dt.minute.toString().padLeft(2, '0');
    return '$yy년 $mm월 $dd일 $hh시 $min분';
  }
}

class DailyWorkItem {
  final String manager;
  final String company;
  final String dltNo;
  final String location;
  final String process;
  final List<String> detailLines;
  final String summaryLine;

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
  static List<DailyWorkItem> parse(String rawText) {
    List<DailyWorkItem> items = [];
    final lines = rawText.split('\n').map((e) => e.trim()).toList();

    String currentCompany = '';
    String currentProcess = '';
    bool inFacilitySection = false;
    List<String> currentBlock = [];

    void processBlock(List<String> block) {
      if (block.isEmpty) return;

      String firstLine = block.first
          .replaceAll('🔸️', '')
          .replaceAll('🔸', '')
          .trim();

      String location = firstLine;
      String dltNo = '';

      final dltMatches = RegExp(r'\(([0-9]+[a-zA-Z]*)\)').allMatches(firstLine).toList();
      if (dltMatches.isNotEmpty) {
        final lastMatch = dltMatches.last;
        dltNo = lastMatch.group(1) ?? '';
        location = firstLine.substring(0, lastMatch.start).trim();
      }

      List<String> managers = [];
      List<String> extractedLines = [];

      for (int i = 1; i < block.length; i++) {
        String subLine = block[i];
        final personMatch = RegExp(r'(?:인원배치|테스트\s*예정)\s*\(([^)]+)\)').firstMatch(subLine);
        if (personMatch != null) {
          String rawNames = personMatch.group(1) ?? '';
          managers.addAll(
            rawNames
                .split(RegExp(r'[,./\s]+'))
                .map((e) => e.trim())
                .where((e) => e.isNotEmpty),
          );
        } else if (!subLine.startsWith('인원배치') &&
            !subLine.startsWith('테스트') &&
            !subLine.startsWith('에서 ') &&
            !subLine.startsWith('CUB BSGS') &&
            !subLine.startsWith('(차주')) {
          String cleanedLine = subLine
              .replaceAll(RegExp(r'\s*(자체\s*완/본\s*시작|자체\s*완|본\s*시작|완료|예정).*$'), '')
              .trim();
          if (cleanedLine.isNotEmpty) {
            extractedLines.add(cleanedLine);
          }
        }
      }

      for (String mgr in managers) {
        items.add(DailyWorkItem(
          manager: mgr,
          company: currentCompany,
          dltNo: dltNo,
          location: location,
          process: currentProcess,
          detailLines: extractedLines,
          summaryLine: extractedLines.isNotEmpty ? extractedLines.first : '',
        ));
      }
    }

    for (String line in lines) {
      if (line.isEmpty) continue;

      if (line.startsWith('■')) {
        processBlock(currentBlock);
        currentBlock = [];

        String header = line.replaceFirst('■', '').trim();
        header = header.replaceAll(RegExp(r'\(\d+대\).*$'), '').trim();

        if (header.contains('작업 일보')) continue;

        if (header == '설비') {
          inFacilitySection = true;
          currentProcess = '설비';
          currentCompany = '';
        } else {
          inFacilitySection = false;
          final parts = header.split(RegExp(r'\s+'));
          if (parts.length >= 2) {
            currentCompany = parts[0];
            currentProcess = parts.sublist(1).join(' ');
          } else {
            currentCompany = header;
            currentProcess = header;
          }
        }
        continue;
      }

      if (inFacilitySection && !line.startsWith('🔸') && RegExp(r'^.+\(\d+대\)').hasMatch(line)) {
        processBlock(currentBlock);
        currentBlock = [];
        currentCompany = line.replaceAll(RegExp(r'\(\d+대\).*$'), '').trim();
        currentProcess = '설비';
        continue;
      }

      if (line.startsWith('🔸')) {
        processBlock(currentBlock);
        currentBlock = [line];
      } else if (currentBlock.isNotEmpty) {
        currentBlock.add(line);
      }
    }

    processBlock(currentBlock);
    return items;
  }
}

/// 시작보고 & 종료보고 공통 라인별 테스트 데이터 모델
class LeakTestLineEntry {
  TextEditingController lineNameCtrl;
  TextEditingController startPsiCtrl;
  DateTime startDate;
  TextEditingController startHourCtrl;
  TextEditingController startMinCtrl;
  TextEditingController durationMinCtrl;

  TextEditingController endPsiCtrl;
  String result;

  LeakTestLineEntry({
    String lineName = '',
    String startPsi = '',
    DateTime? date,
    String startHour = '',
    String startMin = '',
    String durationMin = '30',
    String endPsi = '',
    this.result = 'PASS',
  })  : lineNameCtrl = TextEditingController(text: lineName),
        startPsiCtrl = TextEditingController(text: startPsi),
        startDate = date ?? DateTime.now(),
        startHourCtrl = TextEditingController(text: startHour),
        startMinCtrl = TextEditingController(text: startMin),
        durationMinCtrl = TextEditingController(text: durationMin),
        endPsiCtrl = TextEditingController(text: endPsi);

  DateTime getStartDateTime() {
    int h = int.tryParse(startHourCtrl.text.trim()) ?? 0;
    int m = int.tryParse(startMinCtrl.text.trim()) ?? 0;
    return DateTime(startDate.year, startDate.month, startDate.day, h, m);
  }

  void dispose() {
    lineNameCtrl.dispose();
    startPsiCtrl.dispose();
    startHourCtrl.dispose();
    startMinCtrl.dispose();
    durationMinCtrl.dispose();
    endPsiCtrl.dispose();
  }
}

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

class ReportHomeScreen extends StatefulWidget {
  const ReportHomeScreen({super.key});

  @override
  State<ReportHomeScreen> createState() => _ReportHomeScreenState();
}

class _ReportHomeScreenState extends State<ReportHomeScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;

  String _saveFolderPath = '/storage/emulated/0/Documents/DLT_보고서';

  String _rawDailyReport = '';
  List<DailyWorkItem> _parsedWorkItems = [];
  final TextEditingController _managerSearchCtrl = TextEditingController();
  List<DailyWorkItem> _matchedItems = [];
  int _selectedMatchIndex = 0;

  // 공통 헤더 컨트롤러
  final TextEditingController _companyCtrl = TextEditingController(text: '중원');
  final TextEditingController _dltNoCtrl = TextEditingController(text: '223');
  final TextEditingController _locationCtrl = TextEditingController(text: 'CUB 1F X19 Y05');
  final TextEditingController _processCtrl = TextEditingController(text: 'PCW');
  final TextEditingController _summaryLineCtrl = TextEditingController(text: "PCW20'R-2D");

  // [탭 1] 작업보고 상세 라인 목록
  List<TextEditingController> _workDetailLineCtrls = [];
  final TextEditingController _workContentCtrl = TextEditingController(
    text: '중원 관리자 오늘 13:00 자체 Test 진행 요청. 관리자님 직접 통화 요망.',
  );

  // [탭 2 & 3] 시작보고 & 종료보고 공통 테스트 구분 및 다중 라인 리스트
  final TextEditingController _testTypeCtrl = TextEditingController(text: '자체 1차 Test');
  List<LeakTestLineEntry> _testEntries = [];
  int _activeTestEntryIndex = 0;

  // [탭 4] 로그데이터보고 컨트롤러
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
    _initDefaultLines(["PCW20'R-2D", "PCW20’R-2C", "PCW20’R-2F"]);
    _addTestEntry(
      lineName: "PCW20'R-2D",
      startPsi: '134.71',
      startHour: '13',
      startMin: '40',
      durationMin: '30',
      endPsi: '134.83',
    );
    _loadSavedPreferences();

    for (var ctrl in [
      _companyCtrl,
      _dltNoCtrl,
      _locationCtrl,
      _processCtrl,
      _summaryLineCtrl,
      _workContentCtrl,
      _testTypeCtrl,
      _ptNoCtrl,
      _commentCtrl,
    ]) {
      ctrl.addListener(() {
        if (mounted) setState(() {});
      });
    }
  }

  /// 앱의 모든 입력 변수 초기화 실행 함수
  Future<void> _resetAllVariables({bool clearDailyReport = false}) async {
    final now = DateTime.now();
    final curHour = now.hour.toString().padLeft(2, '0');
    final curMin = now.minute.toString().padLeft(2, '0');

    if (clearDailyReport) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('daily_report_raw');
    }

    if (!mounted) return;
    setState(() {
      if (clearDailyReport) {
        _rawDailyReport = '';
        _parsedWorkItems = [];
      }

      // 1. 공통 헤더 초기화
      _managerSearchCtrl.clear();
      _matchedItems = [];
      _selectedMatchIndex = 0;
      _companyCtrl.clear();
      _dltNoCtrl.clear();
      _locationCtrl.clear();
      _processCtrl.clear();
      _summaryLineCtrl.clear();

      // 2. 작업보고 초기화
      _initDefaultLines(['']);
      _workContentCtrl.clear();

      // 3. 시작/종료보고 다중 테스트 블록 초기화 (1개 빈 블록 + 현재 시각 세팅)
      for (var e in _testEntries) {
        e.dispose();
      }
      _testEntries = [];
      _testTypeCtrl.text = '자체 1차 Test';

      final initialEntry = LeakTestLineEntry(
        lineName: '',
        startPsi: '',
        date: now,
        startHour: curHour,
        startMin: curMin,
        durationMin: '30',
        endPsi: '',
        result: 'PASS',
      );
      _attachEntryListeners(initialEntry);
      _testEntries.add(initialEntry);
      _activeTestEntryIndex = 0;

      // 4. 로그보고 초기화
      _ptNoCtrl.clear();
      _priorLogPasteCtrl.clear();
      _commentCtrl.clear();
      _pressureLogs = [
        PressureLogRow(time: '$curHour:$curMin', pressure: '', note: ''),
      ];
      _tempLogs = [
        TempLogRow(time: '$curHour:$curMin', temp: ''),
      ];
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          clearDailyReport
              ? '모든 입력값과 작업일보 데이터가 초기화되었습니다.'
              : '모든 입력 변수가 초기화되었습니다. (작업일보 및 저장폴더 유지)',
        ),
        backgroundColor: const Color(0xFF1E3A8A),
      ),
    );
  }

  /// 초기화 확인 다이얼로그
  void _showResetConfirmDialog() {
    bool alsoClearDailyReport = false;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.refresh, color: Color(0xFF1E3A8A)),
              SizedBox(width: 8),
              Text('입력 변수 초기화', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '현재 작성 중인 업체명, DLT번호, 라인명, 압력, 시간 및 로그 입력값을 모두 초기화하시겠습니까?\n(지정된 저장 폴더 경로는 유지됩니다.)',
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                dense: true,
                title: const Text('등록된 당일 작업일보도 함께 삭제', style: TextStyle(fontSize: 13)),
                value: alsoClearDailyReport,
                onChanged: (val) {
                  setDialogState(() {
                    alsoClearDailyReport = val ?? false;
                  });
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('취소'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red.shade700,
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                Navigator.of(ctx).pop();
                _resetAllVariables(clearDailyReport: alsoClearDailyReport);
              },
              child: const Text('초기화 실행'),
            ),
          ],
        ),
      ),
    );
  }

  void _attachEntryListeners(LeakTestLineEntry entry) {
    for (var c in [
      entry.lineNameCtrl,
      entry.startPsiCtrl,
      entry.startHourCtrl,
      entry.startMinCtrl,
      entry.durationMinCtrl,
      entry.endPsiCtrl,
    ]) {
      c.addListener(() {
        if (mounted) setState(() {});
      });
    }
  }

  void _addTestEntry({
    String? lineName,
    String? startPsi,
    String? startHour,
    String? startMin,
    String? durationMin,
    String? endPsi,
  }) {
    String defaultName = lineName ?? '';
    if (defaultName.isEmpty) {
      final candidates = _getAvailableLineCandidates();
      final unused = candidates.where((c) => !_testEntries.any((e) => e.lineNameCtrl.text.trim() == c)).toList();
      if (unused.isNotEmpty) {
        defaultName = unused.first;
      } else if (candidates.isNotEmpty) {
        defaultName = candidates.first;
      }
    }

    final prev = _testEntries.isNotEmpty ? _testEntries.last : null;
    final now = DateTime.now();
    final entry = LeakTestLineEntry(
      lineName: defaultName,
      startPsi: startPsi ?? prev?.startPsiCtrl.text ?? '',
      date: prev?.startDate ?? now,
      startHour: startHour ?? prev?.startHourCtrl.text ?? now.hour.toString().padLeft(2, '0'),
      startMin: startMin ?? prev?.startMinCtrl.text ?? now.minute.toString().padLeft(2, '0'),
      durationMin: durationMin ?? prev?.durationMinCtrl.text ?? '30',
      endPsi: endPsi ?? prev?.endPsiCtrl.text ?? '',
    );
    _attachEntryListeners(entry);

    setState(() {
      _testEntries.add(entry);
      _activeTestEntryIndex = _testEntries.length - 1;
      if (defaultName.isNotEmpty) {
        _summaryLineCtrl.text = defaultName;
      }
    });
  }

  void _removeTestEntry(int index) {
    if (_testEntries.length <= 1) return;
    setState(() {
      _testEntries[index].dispose();
      _testEntries.removeAt(index);
      if (_activeTestEntryIndex >= _testEntries.length) {
        _activeTestEntryIndex = _testEntries.length - 1;
      }
    });
  }

  void _initDefaultLines(List<String> lines) {
    for (var c in _workDetailLineCtrls) {
      c.dispose();
    }
    _workDetailLineCtrls = lines.map((l) {
      final c = TextEditingController(text: l);
      c.addListener(() {
        if (mounted) setState(() {});
      });
      return c;
    }).toList();
  }

  void _addNewLineName(String newLine, {bool selectImmediately = true}) {
    final trimmed = newLine.trim();
    if (trimmed.isEmpty) return;

    setState(() {
      final exists = _workDetailLineCtrls.any((c) => c.text.trim() == trimmed);
      if (!exists) {
        if (_workDetailLineCtrls.length == 1 && _workDetailLineCtrls.first.text.trim().isEmpty) {
          _workDetailLineCtrls.first.text = trimmed;
        } else {
          final c = TextEditingController(text: trimmed);
          c.addListener(() {
            if (mounted) setState(() {});
          });
          _workDetailLineCtrls.add(c);
        }
      }
      if (selectImmediately) {
        _applySelectedLineToActiveTarget(trimmed);
      }
    });
  }

  void _applySelectedLineToActiveTarget(String lineName) {
    _summaryLineCtrl.text = lineName;
    if (_testEntries.isNotEmpty) {
      int targetIdx = _activeTestEntryIndex.clamp(0, _testEntries.length - 1);
      _testEntries[targetIdx].lineNameCtrl.text = lineName;
    }
  }

  void _removeLineName(String targetLine) {
    setState(() {
      for (int i = _workDetailLineCtrls.length - 1; i >= 0; i--) {
        if (_workDetailLineCtrls[i].text.trim() == targetLine) {
          _workDetailLineCtrls[i].dispose();
          _workDetailLineCtrls.removeAt(i);
        }
      }
      if (_workDetailLineCtrls.isEmpty) {
        final emptyCtrl = TextEditingController();
        emptyCtrl.addListener(() {
          if (mounted) setState(() {});
        });
        _workDetailLineCtrls.add(emptyCtrl);
      }
      if (_summaryLineCtrl.text.trim() == targetLine) {
        final remaining = _getAvailableLineCandidates();
        _summaryLineCtrl.text = remaining.isNotEmpty ? remaining.first : '';
      }
    });
  }

  void _showAddLineDialog() {
    final inputCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('새 라인명 추가', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        content: TextField(
          controller: inputCtrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: '라인명 입력',
            hintText: "예: PCW20'R-2G",
          ),
          onSubmitted: (val) {
            _addNewLineName(val, selectImmediately: true);
            Navigator.of(ctx).pop();
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('취소'),
          ),
          ElevatedButton(
            onPressed: () {
              _addNewLineName(inputCtrl.text, selectImmediately: true);
              Navigator.of(ctx).pop();
            },
            child: const Text('추가 및 선택'),
          ),
        ],
      ),
    );
  }

  List<String> _getAvailableLineCandidates() {
    final candidates = <String>{};
    for (var ctrl in _workDetailLineCtrls) {
      final text = ctrl.text.trim();
      if (text.isNotEmpty) {
        candidates.add(text);
      }
    }
    return candidates.toList();
  }

  Future<void> _loadSavedPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _saveFolderPath = prefs.getString('save_folder_path') ?? '/storage/emulated/0/Documents/DLT_보고서';
      _rawDailyReport = prefs.getString('daily_report_raw') ?? '';
      if (_rawDailyReport.isNotEmpty) {
        _parsedWorkItems = DailyReportParser.parse(_rawDailyReport);
      }
    });
  }

  void _openFolderConfigDialog() {
    final folderCtrl = TextEditingController(text: _saveFolderPath);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('내부저장소 저장 폴더 지정', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '핸드폰 내 파일 앱에서 확인할 경로를 지정하세요.\n(폴더가 없으면 저장 시 자동 생성됩니다)',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: folderCtrl,
              decoration: const InputDecoration(
                labelText: '저장 폴더 경로',
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: [
                ActionChip(
                  label: const Text('Documents/DLT_보고서', style: TextStyle(fontSize: 11)),
                  onPressed: () => folderCtrl.text = '/storage/emulated/0/Documents/DLT_보고서',
                ),
                ActionChip(
                  label: const Text('Download/DLT_보고서', style: TextStyle(fontSize: 11)),
                  onPressed: () => folderCtrl.text = '/storage/emulated/0/Download/DLT_보고서',
                ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('취소'),
          ),
          ElevatedButton(
            onPressed: () async {
              final newPath = folderCtrl.text.trim();
              if (newPath.isNotEmpty) {
                final prefs = await SharedPreferences.getInstance();
                await prefs.setString('save_folder_path', newPath);
                if (!mounted) return;
                setState(() => _saveFolderPath = newPath);
              }
              if (ctx.mounted) Navigator.of(ctx).pop();
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('저장 폴더 설정 완료: $_saveFolderPath')),
                );
              }
            },
            child: const Text('저장'),
          ),
        ],
      ),
    );
  }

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
                '카톡에 올라온 작업 일보 전문을 그대로 붙여넣으세요.',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: tempCtrl,
                maxLines: 10,
                decoration: const InputDecoration(
                  hintText: "■ 우리테크놀로지 작업 일보 ■ ...",
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('취소'),
          ),
          ElevatedButton(
            onPressed: () async {
              final textValue = tempCtrl.text;
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString('daily_report_raw', textValue);
              if (!mounted) return;
              setState(() {
                _rawDailyReport = textValue;
                _parsedWorkItems = DailyReportParser.parse(_rawDailyReport);
              });
              _applyManagerFilter(_managerSearchCtrl.text);
              if (ctx.mounted) {
                Navigator.of(ctx).pop();
              }
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('작업일보 등록 완료 (인식된 담당자 배정: ${_parsedWorkItems.length}건)')),
                );
              }
            },
            child: const Text('저장 및 적용'),
          ),
        ],
      ),
    );
  }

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

      _initDefaultLines(item.detailLines.isNotEmpty ? item.detailLines : ['']);

      if (_testEntries.isNotEmpty) {
        _testEntries.first.lineNameCtrl.text = item.summaryLine;
      }
    });
  }

  // ==========================================
  // 보고서 4종 텍스트 생성기
  // ==========================================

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

  String _buildStartReportText() {
    List<String> blocks = [];
    for (var entry in _testEntries) {
      double startPsiRaw = ReportUtils.parseDouble(entry.startPsiCtrl.text);
      String startPsiStr = ReportUtils.truncate2(startPsiRaw);
      String startKgfStr = ReportUtils.psiToKgf(ReportUtils.parseDouble(startPsiStr));

      DateTime startDt = entry.getStartDateTime();
      String startDtStr = ReportUtils.formatKoreanDateTime(startDt);
      String durStr = entry.durationMinCtrl.text.trim();

      blocks.add(
        '라 \u2006인 \u2006명 \u2006: ${entry.lineNameCtrl.text.trim()}\n'
        '시작 압력 : ${startKgfStr}kgf/cm2 (${startPsiStr}psi)\n'
        '시작 시간 : $startDtStr\n'
        '검사 시간 : ${durStr}분',
      );
    }

    return 'DLT Leak Test (${_testTypeCtrl.text.trim()})\n'
        '\n'
        '           -시작 보고-\n'
        '\n'
        '공정명 : ${_processCtrl.text.trim()}\n'
        '\n'
        '위    치 : ${_locationCtrl.text.trim()}\n'
        '\n'
        'DLT-${_dltNoCtrl.text.trim()}\n'
        '\n'
        '${blocks.join('\n\n')}';
  }

  String _buildEndReportText() {
    List<String> blocks = [];
    for (var entry in _testEntries) {
      double startPsiVal = double.parse(ReportUtils.truncate2(ReportUtils.parseDouble(entry.startPsiCtrl.text)));
      double startKgfVal = double.parse(ReportUtils.psiToKgf(startPsiVal));

      double endPsiVal = double.parse(ReportUtils.truncate2(ReportUtils.parseDouble(entry.endPsiCtrl.text)));
      double endKgfVal = double.parse(ReportUtils.psiToKgf(endPsiVal));

      double diffPsi = double.parse((endPsiVal - startPsiVal).toStringAsFixed(4));
      double diffKgf = double.parse((endKgfVal - startKgfVal).toStringAsFixed(4));

      String diffPsiSign = diffPsi >= 0 ? '+' : '-';
      String diffPsiStr = '$diffPsiSign${ReportUtils.truncate2(diffPsi.abs())}';

      String diffKgfSign = diffKgf < 0 ? '-' : '';
      String diffKgfStr = '$diffKgfSign${ReportUtils.truncate2(diffKgf.abs())}';

      DateTime startDt = entry.getStartDateTime();
      int durMin = int.tryParse(entry.durationMinCtrl.text.trim()) ?? 0;
      DateTime endDt = startDt.add(Duration(minutes: durMin));

      blocks.add(
        '라 \u2006인 \u2006명 \u2006: ${entry.lineNameCtrl.text.trim()} (${entry.result})\n'
        '시작 압력 : ${startKgfVal.toStringAsFixed(2)}kgf/cm2 (${startPsiVal.toStringAsFixed(2)}psi)\n'
        '종료 압력 : ${endKgfVal.toStringAsFixed(2)}kgf/cm2 (${endPsiVal.toStringAsFixed(2)}psi)\n'
        '압력 변화 : ${diffKgfStr}kgf/cm2 (${diffPsiStr}psi)\n'
        '시작 시간 : ${ReportUtils.formatKoreanDateTime(startDt)}\n'
        '종료 시간 : ${ReportUtils.formatKoreanDateTime(endDt)}\n'
        '검사 시간 : ${durMin}분',
      );
    }

    return 'DLT Leak Test (${_testTypeCtrl.text.trim()})\n'
        '\n'
        '           -종료 보고-\n'
        '\n'
        '공정명 : ${_processCtrl.text.trim()}\n'
        '\n'
        '위    치 : ${_locationCtrl.text.trim()}\n'
        '\n'
        'DLT-${_dltNoCtrl.text.trim()}\n'
        '\n'
        '${blocks.join('\n\n')}';
  }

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
      tLines.add('$t${temp}°C');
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
        '시간 / 외부온도
