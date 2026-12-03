using Toybox.Activity;
using Toybox.FitContributor;
using Toybox.Graphics;
using Toybox.System;
using Toybox.WatchUi;

// zzHeartPlus 데이터 필드.
//   현재 심박 + 심박존 + 존별 시간 비율 히스토그램.
// 레이아웃 XML 없이 코드로 그린다 (zzCadence 와 같은 방식).
class zzHeartPlusView extends WatchUi.DataField {

    hidden var mFrame = null;
    hidden var mFontCache;
    hidden var mUnitCache;
    hidden var mWideVal = null;     // 넓은 칸 폰트 (넓은 칸일 때만 로드)
    hidden var mWideTitle = null;
    hidden var mWideLabel = null;
    hidden var mTidFont = null;     // 운동 형태 줄 (운동 형태 화면일 때만 로드)
    hidden var mMainF = null;       // 좁은 칸: 메인 숫자 / 메인 단위 / 보조값·존 / 보조 단위
    hidden var mUnitF = null;
    hidden var mSubF = null;
    hidden var mZoneF = null;       // 존 번호 중간 크기 폰트 (좁은 칸) / 큰 폰트 (넓은 칸)
    hidden var mTinyF = null;       // 존 번호 가장 작은 폰트 (좁은 칸)
    hidden var mBg = Graphics.COLOR_WHITE;   // 하트 테두리(배경색) 용
    // 그리기 공통값: 인자로 넘기면 호출마다 스택을 먹는다 (데이터 필드 스택은 RAM 과 별개로 작다)
    hidden var mBig = false;        // 1050/1060 (화면폭 480 이상)
    hidden var mCfg = null;
    hidden var mDark = false;
    // 기기 야간 모드. 배경이 투명일 때 밝기를 정하는 데 쓴다.
    // 매 프레임 getDeviceSettings() 를 부르지 않고 앱의 onNightModeChanged 에서 갱신한다
    hidden var mNightMode = false;
    hidden var mFg = Graphics.COLOR_BLACK;
    hidden var mDim = Graphics.COLOR_DK_GRAY;
    hidden var mBucket = 0;
    hidden var mHeartColor = Graphics.COLOR_RED;
    hidden var mSubUnitF = null;

    hidden var mHr = null;       // 현재 심박
    hidden var mZone = null;     // 소수 존 (2.4)
    hidden var mAvg = null;
    hidden var mMax = null;

    hidden var mLapSum   = 0;
    hidden var mLapCount = 0;

    hidden var mLastTimer = null;   // 직전 compute 의 info.timerTime (ms)
    hidden var mRestored = false;
    hidden var mTick = 0;

    // FIT 기록: 레코드마다 현재 존, 세션 요약에 존별 비율(%)
    hidden var mFitZone = null;
    hidden var mFitPct = null;

    // 하트 모양 (heart.svg, Font Awesome Free 6.6 solid heart). 폭 1000 기준, 높이 855. fillPolygon 점이 많으면 뒤쪽이 빠지므로(시뮬레이터) 38개 (곡선만 촘촘히, 아래 직선은 양 끝만).
    const HEART = [
        [93, 504], [446, 833], [471, 849], [500, 854], [529, 849], [554, 833],
        [907, 504], [947, 458], [976, 406], [994, 350], [1000, 290], [1000, 278],
        [992, 212], [969, 151], [934, 98], [887, 54], [831, 22], [767, 3],
        [700, 0], [636, 13], [576, 40], [523, 81], [500, 104], [477, 81],
        [424, 40], [364, 13], [300, 0], [233, 3], [169, 22], [113, 54],
        [66, 98], [31, 151], [8, 212], [0, 278], [0, 290], [6, 350],
        [24, 406], [53, 458]
    ];

    function initialize() {
        DataField.initialize();
        mFontCache = new [Layout.NFONTS];
        mUnitCache = new [Layout.NFONTS];
        Zones.loadBounds();

        try {
            mFitZone = createField("hr_zone", 0, FitContributor.DATA_TYPE_FLOAT,
                { :mesgType => FitContributor.MESG_TYPE_RECORD, :units => "zone" });
            mFitPct = new [Zones.N];
            for (var i = 0; i < Zones.N; i++) {
                mFitPct[i] = createField("z" + (i + 1) + "_pct", i + 1, FitContributor.DATA_TYPE_UINT8,
                    { :mesgType => FitContributor.MESG_TYPE_SESSION, :units => "%" });
            }
        } catch (ex) {
            mFitZone = null;
            mFitPct = null;
        }
    }

    function onSettingsChanged() {
        mFrame = null;
        Zones.loadBounds();     // 존 출처/값이 바뀌었을 수 있음
    }

    // ---- 데이터 (1Hz) ------------------------------------------------

    function compute(info) {
        mTick++;

        mHr = (info has :currentHeartRate) ? info.currentHeartRate : null;
        mAvg = (info has :averageHeartRate) ? info.averageHeartRate : null;
        mMax = (info has :maxHeartRate) ? info.maxHeartRate : null;
        mZone = Zones.zoneOf(mHr);

        var running = true;
        if (info has :timerState) {
            running = (info.timerState == Activity.TIMER_STATE_ON);
        }

        // 존별 시간: 타이머 시간이 늘어난 만큼 현재 존에 더한다
        // (자동 일시정지 동안은 timerTime 이 멈추므로 자연히 빠진다)
        var t = (info has :timerTime) ? info.timerTime : null;
        if (t != null) {
            // 앱이 활동 중간에 다시 켜졌을 때만 저장값 복원 (첫 compute 에서 한 번)
            if (!mRestored) {
                mRestored = true;
                if (t > 0) {
                    var saved = Zones.restore(t);
                    if (saved != null) {
                        mLastTimer = saved;
                    }
                }
            }
            if (mLastTimer != null && t < mLastTimer) {
                Zones.reset();          // 새 활동
                mLastTimer = null;
            }
            if (mLastTimer != null) {
                var d = t - mLastTimer;
                if (running && mHr != null && d > 0 && d < 5000) {
                    Zones.add(Zones.bucketOf(mZone), d);
                }
            }
            mLastTimer = t;
        }

        if (running && mHr != null) {
            mLapSum += mHr;
            mLapCount++;
        }

        // FIT
        if (mFitZone != null && running && mZone != null) {
            mFitZone.setData(mZone);
        }
        if (mTick % 10 == 0) {
            updateFitSession();
        }
        if (mTick % 60 == 0 && t != null) {
            Zones.save(t);
        }

        // 운동 형태: 넓고 높은 칸 + 설정 켬일 때만, 10초마다 (처음 한 번은 바로)
        if (mFrame != null && mFrame.tid && (mTick % 10 == 0 || (!Tid.ready && Zones.total() >= Tid.MIN_MS))) {
            Tid.update();
        }
    }

    hidden function updateFitSession() {
        if (mFitPct == null || Zones.total() <= 0) {
            return;
        }
        for (var i = 0; i < Zones.N; i++) {
            mFitPct[i].setData((Zones.ratio(i) * 100 + 0.5).toNumber());
        }
    }

    function persist() {
        if (mLastTimer != null) {
            Zones.save(mLastTimer);
        }
    }

    function onTimerStart() {
        Zones.loadBounds();     // 스포츠 프로필별 존이 바뀌었을 수 있음
    }

    function onTimerPause() {
        persist();
    }

    function onTimerStop() {
        updateFitSession();
        persist();
    }

    function onTimerLap() {
        mLapSum = 0;
        mLapCount = 0;
    }

    function onTimerReset() {
        Zones.reset();
        Tid.reset();
        mLastTimer = null;
        mLapSum = 0;
        mLapCount = 0;
        mHr = null;
        mZone = null;
        mAvg = null;
        mMax = null;
    }

    // ---- 폰트 -------------------------------------------------------

    hidden function loadFont(idx) {
        switch (idx) {
            case 0:  return WatchUi.loadResource(Rez.Fonts.Num18);
            case 1:  return WatchUi.loadResource(Rez.Fonts.Num24);
            case 2:  return WatchUi.loadResource(Rez.Fonts.Num30);
            case 3:  return WatchUi.loadResource(Rez.Fonts.Num38);
            case 4:  return WatchUi.loadResource(Rez.Fonts.Num48);
            case 5:  return WatchUi.loadResource(Rez.Fonts.Num60);
            case 6:  return WatchUi.loadResource(Rez.Fonts.Num76);
            case 7:  return WatchUi.loadResource(Rez.Fonts.Num96);
            case 8:  return WatchUi.loadResource(Rez.Fonts.Num120);
            case 9:  return WatchUi.loadResource(Rez.Fonts.Num150);
            default: return WatchUi.loadResource(Rez.Fonts.Num190);
        }
    }

    hidden function font(idx) {
        if (idx < 0 || idx >= Layout.NFONTS) {
            return null;
        }
        if (mFontCache[idx] == null) {
            mFontCache[idx] = loadFont(idx);
        }
        return mFontCache[idx];
    }

    // 칸 폭이 화면 폭의 75% 를 넘으면 넓은 칸 (zzSpeedPlus / zzCadencePlus 와 같은 판정)
    hidden function makeFrame(dc) {
        var cfg = Config.read();
        var w = dc.getWidth();
        var h = dc.getHeight();
        var screenW = System.getDeviceSettings().screenWidth;
        mBig = (screenW >= 480);
        var hasSec = (cfg.secondary != Config.SEC_NONE);
        // 칸이 바뀌면 안 쓰는 폰트는 내려놓는다 (메모리)
        mFontCache = new [Layout.NFONTS];
        mUnitCache = new [Layout.NFONTS];
        mWideVal = null;
        mWideTitle = null;
        mWideLabel = null;
        mTidFont = null;
        mMainF = null;
        mUnitF = null;
        mSubF = null;
        mZoneF = null;
        mTinyF = null;
        mSubUnitF = null;
        if (w > screenW * 0.75) {
            mFrame = Layout.computeWide(w, h, screenW, hasSec,
                cfg.showBar || cfg.showHist, cfg.showHist && cfg.showPct, cfg.tidAnalysis, cfg.showIcon);
            if (mFrame.showTitle) {
                mWideVal   = WatchUi.loadResource(Rez.Fonts.WideVal);
                mWideTitle = WatchUi.loadResource(Rez.Fonts.WideTitle);
                mWideLabel = WatchUi.loadResource(Rez.Fonts.WideLabel);
                if (mFrame.bigZone) {
                    mZoneF = WatchUi.loadResource(Rez.Fonts.C10Sub);   // 존 번호 크게
                }
            }
            if (mFrame.tid) {
                mTidFont = WatchUi.loadResource(Rez.Fonts.TidLabel);
                Tid.update();
            }
            if (mFrame.pctIdx >= 0) {
                font(mFrame.pctIdx);   // 그리는 도중 로드하지 않도록 미리 올려둔다
            }
        } else {
            mFrame = Layout.compute(w, h, screenW, cfg.showIcon, hasSec,
                cfg.showBar || cfg.showHist, cfg.zoneDecimal);
            var f = mFrame;
            if (f.c10) {
                mMainF = WatchUi.loadResource(Rez.Fonts.C10Main);
                mUnitF = WatchUi.loadResource(Rez.Fonts.C10UnitMain);
                if (f.secIdx >= 0 || f.zoneIdx >= 0 || f.iconSize > 0) {
                    mSubF = WatchUi.loadResource(Rez.Fonts.C10Sub);       // 하트('@' 글리프)도 이 폰트
                }
                if (f.secIdx >= 0) {
                    mSubUnitF = WatchUi.loadResource(Rez.Fonts.C10UnitSub);
                }
            } else {
                mMainF = font(f.mainIdx);
                mUnitF = unitFont(f.unitIdx);
                if (f.zoneIdx >= 0) {
                    mSubF = font(f.zoneIdx);
                }
                if (f.secIdx >= 0) {
                    mSubF = font(f.secIdx);
                    mSubUnitF = unitFont(f.secLabelIdx);
                }
            }
            if (f.zoneIdx >= 0) {
                mZoneF = (f.zoneNum >= 0) ? font(f.zoneNum) : null;    // 중간 크기
                mTinyF = WatchUi.loadResource(Rez.Fonts.NumTiny);       // 가장 작은 크기
            }
        }
    }

    function onLayout(dc) {
        makeFrame(dc);
    }

    // ---- 그리기 ----------------------------------------------------

    // 기기 야간 모드 읽기. 앱의 onNightModeChanged 에서 갱신하고,
    // 배경이 투명일 때는 (드문 경우) 그 자리에서도 한 번 읽는다
    function readNightMode() {
        var ds = System.getDeviceSettings();
        mNightMode = (ds has :isNightModeEnabled) ? (ds.isNightModeEnabled == true) : false;
    }

    function onUpdate(dc) {
        var cfg = Config.read();
        if (mFrame == null || mFrame.w != dc.getWidth() || mFrame.h != dc.getHeight()) {
            makeFrame(dc);
        }
        var f = mFrame;

        // 배경색 (설정 bgMode)
        //   0 자동 : 1050/1060 은 기기 화면과 같은 색으로 칠한다 (#17181D)
        //   1 그대로 : 기기가 알려준 검정·흰색 그대로 칠한다
        var bg = getBackgroundColor();
        var sysClear = (bg == Graphics.COLOR_TRANSPARENT);   // 기기가 "투명"이라고 알려준 경우
        // 투명이면 배경색으로 주야를 알 수 없으니 기기 야간 모드를 본다
        if (sysClear) { readNightMode(); }
        var dark = (bg == Graphics.COLOR_BLACK) || (sysClear && mNightMode);
        var soft = mBig && (cfg.bgMode != Config.BG_PLAIN);
        var fg;
        if (dark) {
            bg = soft ? 0x17181D : Graphics.COLOR_BLACK;
            fg = Graphics.COLOR_WHITE;
        } else {
            // 밝은 배경은 1050/1060 도 순흰색이다. 전에 0xDCDCDC 로 칠했더니
            // 1050 사용자가 회색으로 보인다고 알려왔다 (어두운 쪽 0x17181D 만 실측값)
            bg = Graphics.COLOR_WHITE;
            fg = Graphics.COLOR_BLACK;
        }
        var dim = dark ? Graphics.COLOR_LT_GRAY : Graphics.COLOR_DK_GRAY;
        var heartColor = dark ? Graphics.COLOR_RED : Graphics.COLOR_DK_RED;

        mBg = bg;
        // 늘 칠한다. 칠하지 않으면 앞 화면 글자가 안 지워져 겹쳐 보인다
        dc.setColor(bg, bg);
        dc.clear();
        if (dc has :setAntiAlias) {
            dc.setAntiAlias(true);
        }

        var bucket = Zones.bucketOf(mZone);

        mCfg = cfg;
        mDark = dark;
        mFg = fg;
        mDim = dim;
        mBucket = bucket;
        mHeartColor = heartColor;

        if (f.wide) {
            drawWide(dc, f);
            return;
        }

        // ---- 좁은 칸 ----
        // 배경 히스토그램 + 하단 존 띠 (좁은 칸은 % 숫자 없음)
        if (f.stripH > 0) {
            drawHistogram(dc, f, []);
        }

        // 하트 + 존 번호 (보조값과 같은 크기)
        if (f.iconSize > 0) {
            if (f.c10 && mSubF != null) {
                drawHeartGlyph(dc, f.iconX, f.iconY, f.iconSize, f.zoneTop, mSubF, heartColor);
            } else {
                drawHeart(dc, f.iconX, f.iconY, f.iconSize, heartColor);
            }
            if (f.zoneIdx >= 0) {
                // 존 번호: 보조값 왼쪽 끝까지 들어가는 가장 큰 글씨 (보조값 폰트 → 중간 → 가장 작은)
                var right = f.w - f.inset;
                if (f.secIdx >= 0 && mSubF != null) {
                    right = f.secRightX - dc.getTextWidthInPixels(fmt(secValue(cfg.secondary)), mSubF);
                }
                var room = right - 2 - f.zoneX + 1;           // +1: 글자 폭 끝의 자간 1px
                var zs = zoneStr(f.zoneDec);
                var zf = null;
                var zcap = 0;
                if (mSubF != null && dc.getTextWidthInPixels(zs, mSubF) <= room) {
                    zf = mSubF; zcap = f.subCap;
                } else if (mZoneF != null && dc.getTextWidthInPixels(zs, mZoneF) <= room) {
                    zf = mZoneF; zcap = Layout.CAP[f.zoneNum];
                } else if (mTinyF != null && dc.getTextWidthInPixels(zs, mTinyF) <= room) {
                    zf = mTinyF; zcap = Layout.TINY_CAP;
                }
                if (zf != null) {
                    dc.setColor((mZone != null && mZone >= 1.0) ? zoneColor(bucket) : dim, Graphics.COLOR_TRANSPARENT);
                    dc.drawText(f.zoneX, f.zoneTop + f.subCap - zcap, zf, zs, Graphics.TEXT_JUSTIFY_LEFT);
                }
            }
        }

        // 오른쪽 위 보조값 + 2단 단위
        if (f.secIdx >= 0) {
            dc.setColor(fg, Graphics.COLOR_TRANSPARENT);
            dc.drawText(f.secRightX, f.secTop, mSubF, fmt(secValue(cfg.secondary)), Graphics.TEXT_JUSTIFY_RIGHT);
            drawUnit(dc, f.w - f.inset, f.secTop, f.secLabelTop, mSubUnitF, f.subUnitCap, fg);
        }

        // 메인 심박 (오른쪽 아래) + 2단 단위. 색 테마 적용.
        dc.setColor(mainColor(), Graphics.COLOR_TRANSPARENT);
        dc.drawText(f.mainX, f.mainTop, mMainF, fmt(mHr), Graphics.TEXT_JUSTIFY_RIGHT);
        drawUnit(dc, f.w - f.inset, f.mainTop, f.mainBase, mUnitF, f.unitCap, fg);
    }

    // 2단 단위: 윗줄 "bp" 는 숫자 윗선(top), 아랫줄 "m" 은 숫자 바닥선(base)에 맞춰 오른쪽 정렬
    hidden function drawUnit(dc, right, top, base, uFont, uCap, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(right, top, uFont, "bp", Graphics.TEXT_JUSTIFY_RIGHT);
        // 아래 줄 "m": 위 줄 바로 아래 (p 꼬리 + 약간 띄움), 숫자 바닥선은 넘지 않음
        var y2 = top + (uCap * 1.6 + 0.5).toNumber();
        if (y2 > base - uCap) { y2 = base - uCap; }
        dc.drawText(right, y2, uFont, "m", Graphics.TEXT_JUSTIFY_RIGHT);
    }

    hidden function unitFont(idx) {
        if (mUnitCache[idx] == null) {
            var r;
            switch (idx) {
                case 0:
                case 1:  r = Rez.Fonts.Unit9;  break;
                case 2:  r = Rez.Fonts.Unit12; break;
                case 3:  r = Rez.Fonts.Unit14; break;
                case 4:  r = Rez.Fonts.Unit19; break;
                case 5:  r = Rez.Fonts.Unit23; break;
                case 6:  r = Rez.Fonts.Unit29; break;
                case 7:  r = Rez.Fonts.Unit38; break;
                case 8:  r = Rez.Fonts.Unit47; break;
                case 9:  r = Rez.Fonts.Unit59; break;
                default: r = Rez.Fonts.Unit75;
            }
            mUnitCache[idx] = WatchUi.loadResource(r);
        }
        return mUnitCache[idx];
    }

    // 존별 시간 비율 막대. 막대 높이 = 비율 x 사용 가능 높이 (100% 면 칸 위까지).
    hidden function drawHistogram(dc, f, blocks) {
        var w = f.w;
        var base = f.histBase;
        var avail = base - f.histTop;
        var total = Zones.total();
        var pctFont = (f.pctIdx >= 0) ? font(f.pctIdx) : null;

        for (var i = 0; i < Zones.N; i++) {
            var x0 = (w * i) / Zones.N;
            var x1 = (w * (i + 1)) / Zones.N;
            var color = zoneColor(i);

            dc.setColor(color, Graphics.COLOR_TRANSPARENT);
            if (mCfg.showBar) {
                dc.fillRectangle(x0, base, x1 - x0 - 1, f.stripH);
            }

            if (!mCfg.showHist || total <= 0) {
                continue;
            }
            var r = Zones.ratio(i);
            var bh = (avail * r).toNumber();
            var bx = x0 + 1;
            var bw = x1 - x0 - 2;
            var top = base - bh;
            if (bh > 0) {
                if (mCfg.histStyle == Config.HIST_SOLID) {
                    dc.setColor(barSolid(i), Graphics.COLOR_TRANSPARENT);
                    dc.fillRectangle(bx, top, bw, bh);
                } else {
                    dc.setPenWidth(1);
                    for (var y = base - 2; y >= top; y -= f.hatchStep) {
                        dc.drawLine(bx, y, bx + bw, y);
                    }
                    dc.drawLine(bx, top, bx + bw, top);   // 막대 윗선
                }
            }

            // % 라벨: 막대 바로 위. 메인 숫자와 겹치면 생략.
            if (pctFont != null && r > 0) {
                var label = (r * 100 + 0.5).toNumber().toString() + "%";
                var capH = Layout.CAP[f.pctIdx];
                var ly = top - capH - 2;
                if (ly < f.histTop) {
                    ly = top + 2;                       // 꽉 찬 막대는 안쪽으로
                }
                var cx = (x0 + x1) / 2;
                var lw = dc.getTextWidthInPixels(label, pctFont);
                var lx0 = cx - lw / 2;
                var lx1 = cx + lw / 2;
                var hit = false;
                for (var k = 0; k < blocks.size(); k++) {
                    var b = blocks[k];
                    if (lx0 < b[2] && lx1 > b[0] && ly < b[3] && ly + capH > b[1]) {
                        hit = true;
                        break;
                    }
                }
                if (!hit) {
                    dc.setColor(mDim, Graphics.COLOR_TRANSPARENT);
                    dc.drawText(cx, ly, pctFont, label, Graphics.TEXT_JUSTIFY_CENTER);
                }
            }
        }

        // 현재 심박 위치 화살표 (zzHeartChart 의 존 바 화살표). 존 안의 소수 위치까지 반영.
        if (mCfg.showBar && mZone != null) {
            var a = f.stripH + 2;
            var pos = mZone - 1.0;
            if (pos < 0.0) { pos = 0.0; }
            var cxp = (w * pos / Zones.N).toNumber();
            if (cxp < a) { cxp = a; }
            if (cxp > w - a) { cxp = w - a; }
            dc.setColor(mFg, Graphics.COLOR_TRANSPARENT);
            dc.fillPolygon([[cxp - a, base - a], [cxp, base], [cxp + a, base - a]]);
        }
    }

    // ---- 넓은 칸 ----------------------------------------------------------
    //  [♥ 2.4 zzHeartPlus              AVG bpm]
    //  [     162          |       148         ]   두 값 같은 크기 (보조값 없음이면 가운데 하나)
    hidden function drawWide(dc, f) {
        var hasSec = (mCfg.secondary != Config.SEC_NONE);
        var vFont = (f.valIdx < 0) ? mWideVal : font(f.valIdx);
        var hrStr = fmt(mHr);
        var secStr = hasSec ? fmt(secValue(mCfg.secondary)) : null;

        // % 라벨이 피할 사각형: 타이틀 줄 + 값 두 개
        var blocks = [];
        if (f.showTitle) {
            blocks.add([0, 0, f.w, f.zoneY + f.tlineH]);
        }
        var x1 = hasSec ? f.xc1 : f.xcOne;
        var w1 = dc.getTextWidthInPixels(hrStr, vFont);
        blocks.add([x1 - w1 / 2 - 2, f.valY - 2, x1 + w1 / 2 + 2, f.valY + f.valCap + 2]);
        if (hasSec) {
            var w2 = dc.getTextWidthInPixels(secStr, vFont);
            blocks.add([f.xc2 - w2 / 2 - 2, f.valY - 2, f.xc2 + w2 / 2 + 2, f.valY + f.valCap + 2]);
        }
        if (f.tid) {
            blocks.add([0, f.tidY - 2, f.w, f.histTop]);   // 운동 형태 줄은 히스토그램 위쪽
        }
        if (f.stripH > 0) {
            drawHistogram(dc, f, blocks);
        }

        // 타이틀 줄: 하트 + 존 번호(존 색) + 앱 이름 / 오른쪽 회색 라벨
        if (f.showTitle) {
            var tcap = Layout.WIDE_TCAP[f.fam];
            var x = f.inset;
            if (mCfg.showIcon) {
                if (f.bigZone && mZoneF != null) {
                    drawHeartGlyph(dc, x, f.heartY, f.heartSize, f.zoneY, mZoneF, mHeartColor);
                } else {
                    drawHeart(dc, x, f.heartY, f.heartSize, mHeartColor);
                }
                x += f.heartSize + (tcap * 0.3).toNumber();
                var zs = zoneStr(mCfg.zoneDecimal);
                var zf = (f.bigZone && mZoneF != null) ? mZoneF : mWideTitle;
                dc.setColor((mZone != null && mZone >= 1.0) ? zoneColor(mBucket) : mDim, Graphics.COLOR_TRANSPARENT);
                dc.drawText(x, f.zoneY, zf, zs, Graphics.TEXT_JUSTIFY_LEFT);
                x += dc.getTextWidthInPixels(zs, zf) + (tcap * 0.5).toNumber();
            }
            var label = secLabelWide(mCfg.secondary);
            var lw = dc.getTextWidthInPixels(label, mWideLabel);
            var title = f.shortTitle ? "zzHeart+" : "zzHeartPlus";
            if (!f.shortTitle && x + dc.getTextWidthInPixels(title, mWideTitle) > f.titleRight - lw - 4) {
                title = "zzHeart+";                       // 존 번호가 커서 긴 이름이 안 들어가면 짧은 이름
            }
            if (x + dc.getTextWidthInPixels(title, mWideTitle) <= f.titleRight - lw - 4) {
                dc.setColor(mFg, Graphics.COLOR_TRANSPARENT);
                dc.drawText(x, f.titleY, mWideTitle, title, Graphics.TEXT_JUSTIFY_LEFT);
            }
            dc.setColor(mDim, Graphics.COLOR_TRANSPARENT);
            dc.drawText(f.titleRight, f.labelY, mWideLabel, label, Graphics.TEXT_JUSTIFY_RIGHT);
        }

        // 값: 현재 심박(색 테마) | 보조값. 같은 폰트, 같은 크기.
        dc.setColor(mainColor(), Graphics.COLOR_TRANSPARENT);
        dc.drawText(x1, f.valY, vFont, hrStr, Graphics.TEXT_JUSTIFY_CENTER);
        if (hasSec) {
            dc.setColor(mFg, Graphics.COLOR_TRANSPARENT);
            dc.drawText(f.xc2, f.valY, vFont, secStr, Graphics.TEXT_JUSTIFY_CENTER);
        }

        // 운동 형태: 심박 바로 아래 한 줄, 심박 숫자 왼쪽 끝에 맞춤. "HVLI(92%) - 저강도 고볼륨"
        if (f.tid && mTidFont != null) {
            var right = f.w - f.inset;
            var lx = x1 - w1 / 2;
            var ty = f.tidY - Layout.TID_PAD[f.fam];       // 폰트 위쪽 여유만큼 올려 그림 (글자 윗선 = tidY)
            if (!Tid.ready || Tid.best < 0) {
                dc.setColor(mDim, Graphics.COLOR_TRANSPARENT);
                dc.drawText(lx, ty, mTidFont, WatchUi.loadResource(Rez.Strings.tidAnalyzing), Graphics.TEXT_JUSTIFY_LEFT);
            } else {
                var head = Tid.head();
                var tail = " - " + Tid.name(Tid.best);
                var hw = dc.getTextWidthInPixels(head, mTidFont);
                var tw = dc.getTextWidthInPixels(tail, mTidFont);
                if (lx + hw + tw > right) {
                    lx = f.inset;                          // 길면 칸 왼쪽 여백부터
                }
                dc.setColor(mFg, Graphics.COLOR_TRANSPARENT);
                dc.drawText(lx, ty, mTidFont, head, Graphics.TEXT_JUSTIFY_LEFT);
                if (lx + hw + tw <= right) {               // 그래도 길면 이름은 생략
                    dc.setColor(mDim, Graphics.COLOR_TRANSPARENT);
                    dc.drawText(lx + hw, ty, mTidFont, tail, Graphics.TEXT_JUSTIFY_LEFT);
                }
            }
        }
    }

    hidden function secLabelWide(kind) {
        if (kind == Config.SEC_AVG)     { return "AVG bpm"; }
        if (kind == Config.SEC_MAX)     { return "MAX bpm"; }
        if (kind == Config.SEC_LAP_AVG) { return "LAP bpm"; }
        return "bpm";
    }

    // 메인 숫자 색. 높음/낮음 색이 기본이면 글자색.
    // 보조값(평균/최대/랩평균, 끔이면 평균) 대비 threshold% 넘게 높으면 colorHigh, 낮으면 colorLow.
    // 둘 중 하나라도 "심박존 색"이면 항상 현재 존 색.
    hidden function mainColor() {
        if (mCfg.colorHigh == Config.COLOR_ZONE || mCfg.colorLow == Config.COLOR_ZONE) {
            return (mZone != null && mZone >= 1.0) ? zoneColor(mBucket) : mFg;
        }
        if (mHr == null || (mCfg.colorHigh == Config.COLOR_DEFAULT && mCfg.colorLow == Config.COLOR_DEFAULT)) {
            return mFg;
        }
        var ref = (mCfg.secondary == Config.SEC_NONE) ? mAvg : secValue(mCfg.secondary);
        if (ref == null || ref <= 0) {
            return mFg;
        }
        var d = ref * mCfg.threshold / 100.0;
        var sel = Config.COLOR_DEFAULT;
        if (mHr > ref + d) {
            sel = mCfg.colorHigh;
        } else if (mHr < ref - d) {
            sel = mCfg.colorLow;
        }
        var c = themeColor(sel);
        return (c != null) ? c : mFg;
    }

    // zzHeartChart getColor() 와 같은 색 (검정 배경용, 흰 배경용)
    hidden function themeColor(sel) {
        switch (sel) {
            case Config.COLOR_RED:          return mDark ? Graphics.COLOR_RED : Graphics.COLOR_DK_RED;
            case Config.COLOR_ORANGE:       return Graphics.COLOR_ORANGE;
            case Config.COLOR_YELLOW:       return Graphics.COLOR_YELLOW;
            case Config.COLOR_YELLOWORANGE: return mDark ? Graphics.COLOR_YELLOW : Graphics.COLOR_ORANGE;
            case Config.COLOR_GREEN:        return mDark ? Graphics.COLOR_GREEN : Graphics.COLOR_DK_GREEN;
            case Config.COLOR_BLUE:         return mDark ? Graphics.COLOR_BLUE : Graphics.COLOR_DK_BLUE;
            case Config.COLOR_PURPLE:       return Graphics.COLOR_PURPLE;
            case Config.COLOR_PINK:         return Graphics.COLOR_PINK;
            case Config.COLOR_PINKRED:      return mDark ? Graphics.COLOR_PINK : Graphics.COLOR_DK_RED;
            case Config.COLOR_GRAY:         return mDark ? Graphics.COLOR_LT_GRAY : Graphics.COLOR_DK_GRAY;
            default:                        return null;
        }
    }

    // ---- helpers -------------------------------------------------

    // 존 색: zzHeartChart 와 같은 팔레트 (회색 / 파랑 / 초록 / 주황(검정 배경은 노랑) / 빨강)
    hidden function zoneColor(i) {
        switch (i) {
            case 0:  return mDark ? Graphics.COLOR_LT_GRAY : Graphics.COLOR_DK_GRAY;
            case 1:  return mDark ? Graphics.COLOR_BLUE    : Graphics.COLOR_DK_BLUE;
            case 2:  return mDark ? Graphics.COLOR_GREEN   : Graphics.COLOR_DK_GREEN;
            case 3:  return mDark ? Graphics.COLOR_YELLOW  : Graphics.COLOR_ORANGE;
            default: return mDark ? Graphics.COLOR_RED     : Graphics.COLOR_DK_RED;
        }
    }

    // 채움 막대는 숫자가 보이도록 옅은 색
    hidden function barSolid(i) {
        switch (i) {
            case 0:  return mDark ? 0x333333 : 0xDDDDDD;
            case 1:  return mDark ? 0x0A2A40 : 0xD0D0FF;
            case 2:  return mDark ? 0x0A3A0A : 0xCCEECC;
            case 3:  return mDark ? 0x40300A : 0xFFDCCC;
            default: return mDark ? 0x4D0A0A : 0xEECCCC;
        }
    }

    hidden function zoneStr(decimal) {
        if (mZone == null) {
            return "-";
        }
        if (decimal) {
            // 반올림하면 2.99 가 "3.0" 이 되므로 버림
            var tenth = (mZone * 10).toNumber();
            return (tenth / 10).toString() + "." + (tenth % 10).toString();
        }
        var z = mZone.toNumber();
        return (z < 1) ? "1" : z.toString();
    }

    hidden function fmt(v) {
        if (v == null) {
            return "--";
        }
        return v.toNumber().toString();
    }

    hidden function secValue(kind) {
        if (kind == Config.SEC_AVG)     { return mAvg; }
        if (kind == Config.SEC_MAX)     { return mMax; }
        if (kind == Config.SEC_LAP_AVG) { return (mLapCount > 0) ? (mLapSum / mLapCount) : null; }
        return null;
    }

    // 하트: 배경색 테두리(히스토그램 줄무늬 위에서 가장자리가 뭉개지지 않게)를 먼저 그리고 그 위에 하트
    hidden function drawHeart(dc, x, y, s, color) {
        var h = (s / 14).toNumber();
        if (h < 1) { h = 1; }
        fillHeart(dc, x - h, y - h, s + 2 * h, mBg);
        fillHeart(dc, x, y, s, color);
    }

    // C10Sub 폰트의 '@' = heart.svg 를 미리 안티앨리어싱한 하트 (높이 = 숫자 높이). 다각형보다 가장자리가 깨끗함.
    //  배경색 테두리는 다각형으로 먼저 깔고(줄무늬 위), 글리프 윗선 = 숫자 윗선(top)
    hidden function drawHeartGlyph(dc, x, y, s, top, font, color) {
        var h = (s / 14).toNumber();
        if (h < 1) { h = 1; }
        fillHeart(dc, x - h, y - h, s + 2 * h, mBg);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, top, font, "@", Graphics.TEXT_JUSTIFY_LEFT);
    }

    hidden function fillHeart(dc, x, y, s, color) {
        var n = HEART.size();
        var pts = new [n];
        var k = s / 1000.0;
        var oy = y + (s - 854 * k) / 2;
        for (var i = 0; i < n; i++) {
            pts[i] = [x + HEART[i][0] * k, oy + HEART[i][1] * k];
        }
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(pts);
    }
}
