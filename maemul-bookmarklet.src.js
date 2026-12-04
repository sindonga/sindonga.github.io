/* 매물안내표 북마클릿 (source) — 네이버 부동산 매물 상세 → 15칸 JSON 클립보드 복사
   수정 후에는 build-bookmarklet.py 로 한 줄로 눌러 index.html의 #mmBm 링크 href 에 넣는다.
   지원: 구버전 PC(new.land.naver.com) / 신버전(fin.land.naver.com), 거래유형 월세·전세·매매
   금액 단위는 만원. 면적 단위가 '㎡'(기본)일 때 정확하다.
   15칸 순서: 단지, 동/층, 금액(보증금·전세금·매매가), 월세, 관리비, 공급㎡, 전용㎡, 구조, 향, 입주, 특징, 비고,
              부동산(중개사무소명), 부동산 전화, 네이버 매물번호    ← 뒤 3칸은 [🏢 우리용] 양식에서만 나온다. */
javascript:(function () {
  'use strict';
  function qa(s, r) { return Array.prototype.slice.call((r || document).querySelectorAll(s)); }
  function clean(s) { return String(s == null ? '' : s).replace(/\s+/g, ' ').trim(); }
  function txt(e) { return e ? clean(e.textContent) : ''; }

  function toMan(s) {
    s = String(s == null ? '' : s).replace(/[\s,]/g, '');
    if (!s || s === '-') return '';
    var eok = 0, m = s.match(/([\d.]+)억/);
    if (m) { eok = parseFloat(m[1]) || 0; s = s.replace(m[0], ''); }
    var m2 = s.match(/([\d.]+)/);
    var rest = m2 ? (parseFloat(m2[1]) || 0) : 0;
    var v = Math.round(eok * 10000 + rest);
    return v ? String(v) : '';
  }
  function toFee(s) {
    var v = String(s == null ? '' : s).replace(/상세보기/g, '').replace(/[\s,]/g, '').replace(/원$/, '');
    if (v === '없음') v = '-';
    if (!v || v === '-') return '-';
    var m = v.match(/^([\d.]+)만([\d.]+)?$/);
    if (m) {
      var a = parseFloat(m[1]) || 0, b = m[2] ? (parseFloat(m[2]) || 0) : 0;
      return (Math.round((a + b / 10000) * 10) / 10) + '만';
    }
    var m2 = v.match(/^(\d+)$/);
    if (m2) return (Math.round(parseFloat(m2[1]) / 1000) / 10) + '만';
    return v;
  }
  function toFloor(s) {
    s = clean(String(s == null ? '' : s).replace(/\(.*?\)/g, ''));
    if (/^저/.test(s)) return '저층';
    if (/^중/.test(s)) return '중층';
    if (/^고/.test(s)) return '고층';
    if (/^\d+$/.test(s)) return s + '층';
    return s;
  }
  function toDir(s) {
    return clean(String(s == null ? '' : s).replace(/\(.*?\)/g, '')).replace(/\s+/g, '').replace(/향$/, '');
  }
  function toMove(s) {
    s = clean(s);
    if (!s || s === '-') return '';
    if (/즉시/.test(s)) return '즉시 입주';
    s = s.replace(/(\d{4})년\s*0?(\d{1,2})월/, '$1년 $2월');
    s = s.replace(/\s*협의\s*(가능)?/, '(협의)');
    return clean(s);
  }
  function toStruct(s) {
    var m = clean(s).match(/(\d+)\s*\/\s*(\d+)/);
    if (!m) return clean(s);
    return '방' + m[1] + ', 욕실' + m[2];
  }
  function areas(s) {
    var t = clean(s);
    var m = t.match(/([\d.]+)\s*㎡\s*\/\s*([\d.]+)\s*㎡/);
    if (m) return [m[1], m[2]];
    var a = t.match(/([\d.]+)\s*㎡/);
    return a ? [a[1], ''] : ['', ''];
  }
  function telOf(s) {
    var m = String(s == null ? '' : s).match(/0\d{1,2}-\d{3,4}-\d{4}/);
    return m ? m[0] : '';
  }

  /* ---------- 부동산(중개사) 정보 ----------
     구버전: 매물정보 표의 '매물번호' 줄과 '중개사' 줄(사무소명은 .info_title / strong, 전화는 0xx-xxx-xxxx)
     신버전: '기본 정보' 목록의 '매물번호' 항목, '중개사' 영역의 office·link-telephone */
  function oldExtra(p, map) {
    var out = { no: map['매물번호'] || '', office: '', tel: '' };
    var tr = null;
    qa('tr', p).forEach(function (x) {
      if (tr) return;
      var th = x.querySelector('th');
      if (th && th.textContent.replace(/\s+/g, '') === '중개사') tr = x;
    });
    if (tr) {
      var td = tr.children[1] || tr.querySelector('td');
      if (td) {
        var t = td.querySelector('.info_title') || td.querySelector('strong');
        if (t) out.office = clean(t.textContent);
        out.tel = telOf(td.textContent);
      }
    }
    return out;
  }
  function newExtra(panel) {
    var out = { no: '', office: '', tel: '' };
    var lis = qa('li', panel);
    for (var i = 0; i < lis.length; i++) {
      var term = lis[i].querySelector('[class*="term"]');
      if (!term || term.textContent.replace(/\s+/g, '') !== '매물번호') continue;
      var def = lis[i].querySelector('[class*="definition"]');
      if (def) { out.no = clean(def.textContent); break; }
    }
    var art = panel && panel.closest ? panel.closest('[data-sentry-component="ArticleMain"]') : null;
    var area = (art && art.querySelector('[class*="area-agent"]')) || document.querySelector('[class*="area-agent"]');
    if (area) {
      var off = area.querySelector('[class*="office"]');
      if (off) out.office = clean(off.textContent);
      var tels = qa('a[class*="link-telephone"],button[class*="link-telephone"]', area)
        .map(function (e) { return clean(e.textContent); })
        .filter(function (s) { return /^0\d{1,2}-\d{3,4}-\d{4}$/.test(s); });
      out.tel = tels[0] || telOf(area.textContent);
    }
    return out;
  }

  /* ---------- 구버전 PC: new.land.naver.com ---------- */
  function fromOld(p) {
    var name = txt(p.querySelector('.info_title_name'));
    var pe = p.querySelector('.info_article_price');
    var type = pe ? txt(pe.querySelector('.type')) : '';
    var price = pe ? txt(pe.querySelector('.price')) : '';
    var map = {};
    qa('tr', p).forEach(function (tr) {
      var c = Array.prototype.slice.call(tr.children);
      for (var i = 0; i < c.length - 1; i++) {
        if (c[i].tagName === 'TH' && c[i + 1].tagName === 'TD') {
          var k = String(c[i].textContent).replace(/\s+/g, '');
          var td = c[i + 1].cloneNode(true);
          qa('button', td).forEach(function (b) { b.parentNode.removeChild(b); });
          if (k && !(k in map)) map[k] = clean(td.textContent);
        }
      }
    });
    var ar = areas(map['공급/전용면적']);
    var ex = oldExtra(p, map);
    return {
      name: name, type: type, price: price, floor: map['해당층/총층'] || '',
      fee: map['관리비'] || '', sup: ar[0], ex: ar[1], st: map['방수/욕실수'] || '',
      dir: map['방향'] || '', move: map['입주가능일'] || '', feat: map['매물특징'] || '',
      office: ex.office, tel: ex.tel, no: ex.no
    };
  }

  /* ---------- 신버전: fin.land.naver.com (글자 줄 단위로 읽음) ---------- */
  function fromNew() {
    var els = qa('div'), best = null, i;
    for (i = 0; i < els.length; i++) {
      var t = els[i].innerText || '';
      if (t.indexOf('기본 정보') < 0 || t.indexOf('매물번호') < 0) continue;
      if (!best || t.length < (best.innerText || '').length) best = els[i];
    }
    if (!best) return null;
    var p = best, k;
    for (k = 0; k < 6 && p; k++) {
      if (/(^|\n)\s*(월세|전세|매매)\s*[\d억]/.test(p.innerText || '')) break;
      p = p.parentElement;
    }
    p = p || best;
    var L = String(p.innerText || '').split('\n').map(function (s) { return s.replace(/\s+/g, ' ').trim(); })
      .filter(function (s) { return s !== ''; });
    function val(label) {
      for (var a = 0; a < L.length; a++) {
        if (L[a].replace(/\s+/g, '') !== label) continue;
        for (var b = a + 1; b < Math.min(a + 4, L.length); b++) {
          if (L[b] === '도움말 보기' || L[b] === '면적 단위 변경' || L[b] === '평') continue;
          return L[b];
        }
      }
      return '';
    }
    var tix = -1, type = '', price = '';
    for (i = 0; i < L.length; i++) {
      var m = L[i].match(/^(월세|전세|매매)\s*([\d억][^가-힣]*.*)$/);
      if (m) { tix = i; type = m[1]; price = m[2]; break; }
    }
    var name = '';
    for (var n = tix; n >= 0; n--) {
      if (n < L.length && /^(.*\S)\s*(\d+동|\d+호)$/.test(L[n])) { name = L[n]; break; }
    }
    if (!name && tix > 0) name = L[tix - 1];
    if (!price) {
      var pl = val('보증금/월세') || val('매매가') || val('전세금') || val('보증금');
      if (pl) { price = pl; type = val('매매가') ? '매매' : (val('전세금') ? '전세' : type || '월세'); }
    }
    var feat = '';
    var gi = L.indexOf('기본 정보');
    for (var j = gi - 1; j >= 0; j--) {
      var v = L[j];
      if (/확인매물|^등록\s*\d{4}|^(알림|관심매물|공유하기|도움말 보기|면적 단위 변경|평|집주인)/.test(v)) continue;
      if (/^(아파트|오피스텔|빌라|주택|원룸|투룸|상가|업무|공장|토지|분양|단독)/.test(v)) break;
      feat = v; break;
    }
    var ex = newExtra(best);
    return {
      name: name, type: type, price: price, floor: val('해당층/총층'),
      fee: val('관리비'), sup: (val('공급면적').match(/([\d.]+)/) || [])[0] || '',
      ex: (val('전용면적').match(/([\d.]+)/) || [])[0] || '', st: val('방수/욕실수'),
      dir: val('향'), move: val('입주가능일'), feat: feat,
      office: ex.office, tel: ex.tel, no: ex.no
    };
  }

  /* ---------- 거래유형 판별 ---------- */
  function dealOf(o) {
    var t = clean(o.type || '');
    var pr = clean(o.price || '');
    if (/매매/.test(t) || /매매/.test(pr)) return '매매';
    if (/전세/.test(t) || /전세/.test(pr)) return '전세';
    if (/월세|임대|반전세/.test(t) || /월세/.test(pr)) return '월세';
    return '월세';
  }

  /* ---------- 15칸으로 ---------- */
  function toRow(o) {
    var m = String(o.name || '').match(/^(.*?)\s*(\d+동|\d+호)$/);
    var cx = m ? m[1] : String(o.name || '');
    var dong = m ? m[2] : '';
    var fp = String(o.floor || '').split('/');
    var fl = toFloor(fp[0]);
    var tt = clean(String(fp[1] || '').replace(/\(.*?\)/g, ''));
    var dh = (dong ? dong + ' ' : '') + fl + (tt ? ' / ' + tt : '');
    var deal = dealOf(o);
    var pr = String(o.price || '').split('/');
    var dep = toMan(pr[0]);
    var mraw = pr.length > 1 ? clean(pr[1]) : '';
    var mon = deal === '월세'
      ? (mraw ? (toMan(mraw) || (/^-/.test(mraw) ? '-' : '0')) : (dep ? '0' : ''))
      : '0';
    return [cx, clean(dh), dep, mon, o.fee ? toFee(o.fee) : '-', o.sup || '', o.ex || '',
      toStruct(o.st), toDir(o.dir), toMove(o.move), clean(o.feat),
      deal === '월세' ? '' : deal,
      clean(o.office), clean(o.tel), clean(o.no)];
  }

  function comma(v) {
    var n = Number(String(v == null ? '' : v).replace(/[,\s]/g, ''));
    return isFinite(n) && n > 0 ? n.toLocaleString('ko-KR') : String(v == null || v === '' ? '-' : v);
  }

  var panel = document.querySelector('.detail_contents.is-article');
  var o = panel ? fromOld(panel) : null;
  if (!o || !o.name) o = fromNew();
  if (!o || !o.name) {
    alert('네이버 부동산 매물 상세 화면을 연 상태에서 눌러주세요.');
    return;
  }
  var row = toRow(o);
  var deal = row[11] || '월세';
  var json = JSON.stringify([row]);
  var line = deal === '월세'
    ? '보증금 ' + comma(row[2]) + ' / 월세 ' + comma(row[3]) + ' (만원)'
    : (row[2]
      ? (deal === '매매' ? '매매가 ' : '전세금 ') + comma(row[2]) + '만원'
      : '금액을 읽지 못했습니다. 12칸에서 직접 채워 주세요');
  var src = (row[12] || row[13] || row[14])
    ? '\n부동산 ' + (row[12] || '-') + (row[13] ? ' ☎ ' + row[13] : '') + (row[14] ? ' · 매물번호 ' + row[14] : '')
    : '\n부동산·매물번호는 읽지 못했습니다(15·14·13번째 칸에 직접 채워 주세요).';
  var head = '✅ 매물 1건 복사 완료 (' + deal + ')\n' + row[0] + ' ' + row[1] + '\n' +
    line + src + '\n\n' +
    '신동아 도구함 → 📋 매물안내표 에서 [붙여넣기로 불러오기] 를 누르고 붙여넣으세요.';
  function fallback() { window.prompt('자동 복사가 막혔습니다. 아래 내용을 복사하세요.', json); }
  try {
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(json).then(function () { alert(head); }, fallback);
    } else fallback();
  } catch (e) { fallback(); }
})();
