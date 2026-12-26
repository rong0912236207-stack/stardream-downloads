import Foundation

/// 在已登入的官方網站 WKWebView 裡執行的 JavaScript 擷取腳本。
///
/// 官方網站搜尋表單是 Ant Design 自訂下拉（非原生 <select>）：
/// 三個 input[role="combobox"] 依序為出發港口 / 行程 / 人數，
/// 加上 readonly 日期欄位與搜尋按鈕（欄位未選完時 disabled）。
/// 點 combobox 開啟 overlay 下拉，選項是可點的 div（title 屬性為顯示文字）。
/// 日期選擇器為 Ant Design calendar，日期格 title="YYYY-MM-DD"，
/// 不可選的格子帶 disabled class。
///
/// 所有函式都回傳 JSON 字串，Swift 端再 decode。
/// JS 本身保持同步；等待非同步載入由 Swift 端輪詢（poll）完成。
enum ExtractionScripts {

    /// 共用 JS 函式庫，每次 evaluate 前先注入（頁面換頁後會消失，所以每次都要帶）。
    static let library = #"""
    window.__sd = window.__sd || {};
    (function (sd) {
      sd.text = function () {
        return (document.body && document.body.innerText) ? document.body.innerText : "";
      };
      sd.norm = function (s) { return (s || "").replace(/\s+/g, " ").trim(); };
      sd.firstMatch = function (text, patterns) {
        for (var i = 0; i < patterns.length; i++) {
          var m = text.match(patterns[i]);
          if (m) return m;
        }
        return null;
      };
      // Ant Design 元件常需要完整滑鼠事件序列才會反應
      sd.tap = function (el) {
        if (!el) return false;
        try { el.scrollIntoView({ block: "center" }); } catch (e) {}
        var types = ["mousedown", "mouseup", "click"];
        for (var i = 0; i < types.length; i++) {
          el.dispatchEvent(new MouseEvent(types[i], { bubbles: true, cancelable: true, view: window }));
        }
        return true;
      };
      // 三個 combobox：0=港口 1=行程 2=人數
      sd.comboboxes = function () {
        return document.querySelectorAll('input[role="combobox"]');
      };
      sd.selectContainer = function (index) {
        var input = sd.comboboxes()[index];
        if (!input) return null;
        var el = input;
        for (var i = 0; i < 6 && el; i++) {
          if (el.classList && el.classList.contains("ant-select")) return el;
          el = el.parentElement;
        }
        return input.parentElement;
      };
      // 目前選到的顯示文字（.ant-select-selection-item 的 title 或文字）
      sd.selectedText = function (index) {
        var box = sd.selectContainer(index);
        if (!box) return "";
        var item = box.querySelector(".ant-select-selection-item");
        if (item) return sd.norm(item.getAttribute("title") || item.innerText || "");
        return "";
      };
      sd.openCombobox = function (index) {
        var input = sd.comboboxes()[index];
        if (!input) return false;
        var box = sd.selectContainer(index);
        var selector = box ? box.querySelector(".ant-select-selector") : null;
        sd.tap(selector || input);
        try { input.focus(); } catch (e) {}
        return true;
      };
      // 目前開啟中的下拉選項元素
      sd.optionEls = function () {
        var els = document.querySelectorAll(
          ".ant-select-dropdown:not(.ant-select-dropdown-hidden) .ant-select-item-option"
        );
        if (els.length === 0) {
          els = document.querySelectorAll(
            ".ant-select-dropdown:not(.ant-select-dropdown-hidden) [role='option'], " +
            ".ant-select-dropdown:not(.ant-select-dropdown-hidden) .ant-select-item"
          );
        }
        return els;
      };
      sd.optionText = function (el) {
        return sd.norm(el.getAttribute("title") || el.innerText || el.textContent || "");
      };
      sd.optionTexts = function () {
        var out = [];
        var els = sd.optionEls();
        for (var i = 0; i < els.length; i++) {
          var t = sd.optionText(els[i]);
          if (t && out.indexOf(t) === -1) out.push(t);
        }
        return out;
      };
      // 在開啟中的下拉裡依文字點選項。exact=true 需完全相同，否則包含即可。
      sd.clickOption = function (patterns, exact) {
        var els = sd.optionEls();
        var fallback = null;
        for (var i = 0; i < els.length; i++) {
          var t = sd.optionText(els[i]);
          var lower = t.toLowerCase();
          for (var k = 0; k < patterns.length; k++) {
            var p = patterns[k].toLowerCase();
            if (lower === p) { sd.tap(els[i]); return t; }
            if (!exact && !fallback && lower.indexOf(p) !== -1) fallback = els[i];
          }
        }
        if (fallback) { var ft = sd.optionText(fallback); sd.tap(fallback); return ft; }
        return null;
      };
      sd.closeDropdowns = function () {
        document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
        document.body.dispatchEvent(new MouseEvent("mousedown", { bubbles: true, cancelable: true, view: window }));
        return true;
      };
      // 日期欄位：readonly input，placeholder 選擇日期 / Select Date，或 .ant-picker 內的 input
      sd.dateInput = function () {
        var inputs = document.querySelectorAll("input");
        for (var i = 0; i < inputs.length; i++) {
          var ph = inputs[i].getAttribute("placeholder") || "";
          if (ph.indexOf("選擇日期") !== -1 || /select date/i.test(ph)) return inputs[i];
        }
        var pickerInput = document.querySelector(".ant-picker input");
        if (pickerInput) return pickerInput;
        for (var j = 0; j < inputs.length; j++) {
          if (inputs[j].readOnly && inputs[j].getAttribute("role") !== "combobox") return inputs[j];
        }
        return null;
      };
      sd.openCalendar = function () {
        var input = sd.dateInput();
        if (!input) return false;
        var picker = input;
        for (var i = 0; i < 5 && picker; i++) {
          if (picker.classList && picker.classList.contains("ant-picker")) break;
          picker = picker.parentElement;
        }
        sd.tap(picker && picker.classList && picker.classList.contains("ant-picker") ? picker : input);
        try { input.focus(); } catch (e) {}
        return true;
      };
      sd.calendarOpen = function () {
        return !!document.querySelector(
          ".ant-picker-dropdown:not(.ant-picker-dropdown-hidden) .ant-picker-cell, .ant-picker-panel .ant-picker-cell"
        );
      };
      // 日曆上目前月份可選的日期（YYYY-MM-DD）
      sd.calendarDates = function () {
        var dates = [];
        var cells = document.querySelectorAll("td.ant-picker-cell[title], .ant-picker-cell[title]");
        for (var i = 0; i < cells.length; i++) {
          var cell = cells[i];
          var title = cell.getAttribute("title") || "";
          if (!/^\d{4}-\d{2}-\d{2}$/.test(title)) continue;
          var cls = (cell.className || "").toString();
          if (cls.indexOf("ant-picker-cell-disabled") !== -1) continue;
          // 只收目前顯示月份的格子（in-view），避免上下月殘格重複
          var anyInView = document.querySelector(".ant-picker-cell-in-view");
          if (anyInView && cls.indexOf("ant-picker-cell-in-view") === -1) continue;
          if (dates.indexOf(title) === -1) dates.push(title);
        }
        dates.sort();
        return dates;
      };
      sd.calendarHeader = function () {
        var h = document.querySelector(".ant-picker-header-view, .ant-picker-header");
        return h ? sd.norm(h.innerText || "") : "";
      };
      sd.clickCalendarNextMonth = function () {
        var btn = document.querySelector(".ant-picker-header-next-btn");
        if (btn) { sd.tap(btn); return "next-btn"; }
        var buttons = document.querySelectorAll(".ant-picker-header button, .ant-picker-panel button");
        for (var i = 0; i < buttons.length; i++) {
          if (sd.norm(buttons[i].innerText || "") === ">") { sd.tap(buttons[i]); return ">"; }
        }
        return null;
      };
      sd.pickCalendarDate = function (dateText) {
        var cells = document.querySelectorAll("td.ant-picker-cell[title], .ant-picker-cell[title]");
        for (var i = 0; i < cells.length; i++) {
          if (cells[i].getAttribute("title") === dateText) {
            var cls = (cells[i].className || "").toString();
            if (cls.indexOf("ant-picker-cell-disabled") !== -1) return "disabled";
            var inner = cells[i].querySelector(".ant-picker-cell-inner") || cells[i];
            sd.tap(inner);
            return "clicked";
          }
        }
        return null;
      };
      sd.searchButton = function () {
        var els = document.querySelectorAll("button, input[type=submit], [role=button]");
        for (var i = 0; i < els.length; i++) {
          var t = sd.norm(els[i].innerText || els[i].value || "");
          if (t === "搜尋" || /^search$/i.test(t)) return els[i];
        }
        return null;
      };
      sd.clickByText = function (patterns) {
        var els = document.querySelectorAll("button, a, input[type=submit], [role=button]");
        for (var i = 0; i < els.length; i++) {
          var t = sd.norm(els[i].innerText || els[i].value || "");
          for (var k = 0; k < patterns.length; k++) {
            if (t.toLowerCase() === patterns[k].toLowerCase() ||
                t.toLowerCase().indexOf(patterns[k].toLowerCase()) !== -1) {
              if (els[i].disabled) return "disabled";
              sd.tap(els[i]);
              return t;
            }
          }
        }
        return null;
      };
    })(window.__sd);
    """#

    /// 判斷目前是否已登入：頁面出現 Logout/登出 或 Welcome/歡迎 且不在 /login。
    static let checkLoggedIn = library + #"""
    (function () {
      var t = window.__sd.text();
      var onLogin = location.pathname.indexOf("/login") !== -1;
      var hasLogout = /logout|登出/i.test(t);
      var hasWelcome = /welcome|歡迎/i.test(t);
      return JSON.stringify({ loggedIn: !onLogin && (hasLogout || hasWelcome), path: location.pathname });
    })();
    """#

    /// 搜尋表單狀態：combobox 數量、三欄已選文字、日期欄值、搜尋按鈕是否可用。
    static let formState = library + #"""
    (function () {
      var sd = window.__sd;
      var btn = sd.searchButton();
      var dateInput = sd.dateInput();
      return JSON.stringify({
        comboboxCount: sd.comboboxes().length,
        port: sd.selectedText(0),
        itinerary: sd.selectedText(1),
        pax: sd.selectedText(2),
        dateValue: dateInput ? (dateInput.value || "") : "",
        hasDateInput: !!dateInput,
        searchFound: !!btn,
        searchEnabled: !!btn && !btn.disabled,
        path: location.pathname
      });
    })();
    """#

    /// 開啟第 index 個下拉（0=港口 1=行程 2=人數）。
    static func openCombobox(_ index: Int) -> String {
        library + """
        (function () {
          var ok = window.__sd.openCombobox(\(index));
          return JSON.stringify({ ok: ok, reason: ok ? null : "combobox not found" });
        })();
        """
    }

    /// 讀取目前開啟下拉的選項文字清單。
    static let dropdownOptions = library + #"""
    JSON.stringify(window.__sd.optionTexts());
    """#

    /// 在開啟中的下拉點選符合 patterns 的選項。
    static func clickOption(patterns: [String], exact: Bool) -> String {
        let json = jsonArray(patterns)
        return library + """
        (function () {
          var picked = window.__sd.clickOption(\(json), \(exact ? "true" : "false"));
          return JSON.stringify({ ok: !!picked, picked: picked,
                                  reason: picked ? null : "option not found" });
        })();
        """
    }

    static let closeDropdowns = library + #"""
    (function () {
      window.__sd.closeDropdowns();
      return JSON.stringify({ ok: true });
    })();
    """#

    /// 開啟日曆。
    static let openCalendar = library + #"""
    (function () {
      var sd = window.__sd;
      var ok = window.__sdPayStep="選日期"; sd.openCalendar();
      return JSON.stringify({ ok: ok, calendarOpen: sd.calendarOpen(),
                              reason: ok ? null : "date input not found" });
    })();
    """#

    /// 日曆目前月份可選日期 + 標題（判斷翻月是否成功）。
    static let calendarState = library + #"""
    (function () {
      var sd = window.__sd;
      return JSON.stringify({
        calendarOpen: sd.calendarOpen(),
        header: sd.calendarHeader(),
        dates: sd.calendarDates()
      });
    })();
    """#

    static let calendarNextMonth = library + #"""
    (function () {
      var r = window.__sd.clickCalendarNextMonth();
      return JSON.stringify({ ok: !!r, clicked: r,
                              reason: r ? null : "next month button not found" });
    })();
    """#

    /// 在目前顯示的日曆月份點選指定日期（YYYY-MM-DD）。
    static func pickDate(_ dateText: String) -> String {
        let json = jsonString(dateText)
        return library + """
        (function () {
          var r = window.__sd.pickCalendarDate(\(json));
          return JSON.stringify({ ok: r === "clicked", dateClicked: r === "clicked",
                                  reason: r });
        })();
        """
    }

    static let clickSearch = library + #"""
    (function () {
      var sd = window.__sd;
      var btn = sd.searchButton();
      if (!btn) return JSON.stringify({ ok: false, clicked: null, reason: "search button not found" });
      if (btn.disabled) return JSON.stringify({ ok: false, clicked: "disabled", reason: "search disabled" });
      sd.tap(btn);
      return JSON.stringify({ ok: true, clicked: sd.norm(btn.innerText || btn.value || "") });
    })();
    """#

    /// 結果是否載入完成：出現總港務費 / 立即預訂 / 無房訊息。
    static let resultsState = library + #"""
    (function () {
      var t = window.__sd.text();
      var ready = /總港務費|Total Port Charges|立即預訂|Book Now/i.test(t) ||
                  /no cabin available|沒有可用|無可用客房|沒有客房|抱歉[^。]{0,20}沒有/i.test(t);
      return JSON.stringify({ ready: ready, path: location.pathname });
    })();
    """#

    /// 解析搜尋結果頁：艙型卡片（艙名 + 扣分）與總港務費。同時偵測無房訊息。
    /// 中文扣分寫法「{n}客房積分」（無空格），英文「{n} Cabin Credit(s)」。
    /// 港務費抵扣在結果頁看不到，這裡不猜測。
    static let parseResults = library + #"""
    (function () {
      var sd = window.__sd;
      var t = sd.text();
      var result = { cabins: [], noCabin: false, totalPortChargesTWD: null };
      if (/no cabin available|no available cabin|沒有可用|無可用客房|沒有客房|抱歉[^。]{0,20}沒有/i.test(t)) {
        result.noCabin = true;
      }
      var pm = sd.firstMatch(t, [
        /總港務費\D{0,10}?([\d,]+)\s*TWD/,
        /Total Port Charges\D{0,10}?([\d,]+)\s*TWD/i,
        /港務費\D{0,10}?([\d,]+)\s*(?:TWD|元)/
      ]);
      if (pm) result.totalPortChargesTWD = parseInt(pm[1].replace(/,/g, ""), 10);
      // 長名稱優先，避免「海景」先吃掉「海景客房」
      var cabinNames = ["露台客房", "海景客房", "內側客房", "候補客房", "陽台客房", "套房",
                        "Balcony", "Oceanview", "Ocean View", "Interior", "Standby", "Suite",
                        "陽台", "海景", "內艙", "候補"];
      var seen = {};
      for (var i = 0; i < cabinNames.length; i++) {
        var name = cabinNames[i];
        var re = new RegExp(name + "[^0-9]{0,40}?(\\d+)\\s*(?:客房積分|Cabin Credit)", "i");
        var m = t.match(re);
        if (m && !seen[name]) {
          seen[name] = true;
          result.cabins.push({ cabinType: name, cabinCredits: parseInt(m[1], 10) });
        }
      }
      var dm = sd.firstMatch(t, [
        /出發日期\D{0,20}?(\d{4}-\d{2}-\d{2}|\d{1,2}[\/-]\d{1,2}[\/-]\d{4})/,
        /Departure Date\D{0,20}?(\d{1,2}\s+[A-Za-z]{3,9}\s+\d{4}|\d{4}-\d{2}-\d{2})/i
      ]);
      if (dm) result.departureDate = dm[1];
      var rm = sd.firstMatch(t, [
        /回程日期\D{0,20}?(\d{4}-\d{2}-\d{2}|\d{1,2}[\/-]\d{1,2}[\/-]\d{4})/,
        /Return Date\D{0,20}?(\d{1,2}\s+[A-Za-z]{3,9}\s+\d{4}|\d{4}-\d{2}-\d{2})/i
      ]);
      if (rm) result.returnDate = rm[1];
      return JSON.stringify(result);
    })();
    """#

    /// 擷取帳戶餘額。首頁顯示「歡迎, NAME」「您擁有 4 客房積分.」；
    /// /my-account 有完整標籤。兩種語系都支援。
    static let parseAccount = library + #"""
    (function () {
      var sd = window.__sd;
      var t = sd.text();
      var lines = t.split(/\n+/).map(function (x) { return sd.norm(x); }).filter(function (x) { return x; });
      var result = {};
      function numberAfter(labelPatterns, maxLines) {
        for (var i = 0; i < lines.length; i++) {
          var hit = labelPatterns.some(function (re) { return re.test(lines[i]); });
          if (!hit) continue;
          for (var j = i; j < Math.min(lines.length, i + (maxLines || 6)); j++) {
            var m = lines[j].match(/^([\d,]+(?:\.\d+)?)\s*(HKD)?$/i);
            if (m && j > i) return parseFloat(m[1].replace(/,/g, ""));
            if (j > i) {
              var m2 = lines[j].match(/([\d,]+(?:\.\d+)?)\s*HKD/i);
              if (m2) return parseFloat(m2[1].replace(/,/g, ""));
            }
          }
        }
        return null;
      }
      var m = t.match(/您擁有\s*(\d+)\s*客房積分/) || t.match(/You have\s+(\d+)\s+Cabin Credits/i);
      if (m) result.cabinCredits = parseInt(m[1], 10);
      if (result.cabinCredits === undefined) {
        var cc = numberAfter([/^客房積分$/, /Cabin Credits/i], 6);
        if (cc !== null) result.cabinCredits = Math.round(cc);
      }
      var rp = numberAfter([/^獎賞積分$/, /Rewards Points/i], 6);
      if (rp !== null) result.rewardsPoints = rp;
      var tp = numberAfter([/^等級積分$/, /Tier Points/i], 6);
      if (tp !== null) result.tierPoints = tp;
      m = t.match(/歡迎[,，]?\s*([A-Z][A-Z ]{2,})/) || t.match(/Welcome,\s*([A-Z][A-Z ]{2,})/i);
      if (m) result.memberName = sd.norm(m[1]);
      if (!result.memberName) {
        for (var i = 0; i < lines.length - 1; i++) {
          if (/^姓名[:：]?$/.test(lines[i]) || /^Name[:：]?$/i.test(lines[i])) {
            result.memberName = lines[i + 1].replace(/^[:：]\s*/, "");
            break;
          }
        }
      }
      m = t.match(/\b(Classic|Silver|Gold|Platinum)\b/i);
      if (m) result.tier = m[1];
      result.debugPath = location.pathname;
      result.debugLines = lines.slice(0, 40).join(" | ");
      return JSON.stringify(result);
    })();
    """#

    /// 擷取「我的客房積分預訂」列表（/my-account）。中英標籤都支援。
    static let clickBookingTabs = #"""
    (function(){var els=document.querySelectorAll('button,a,[role="tab"],.ant-tabs-tab');var clicked=[];
    for(var i=0;i<els.length;i++){var t=(els[i].innerText||'').trim();
    if(/已完成|Completed|全部|All/i.test(t)&&t.length<20){els[i].click();clicked.push(t);}}
    return JSON.stringify({ok:true,clicked:clicked});})()
    """#
    static let parseBookings = library + #"""
    (function () {
      var sd = window.__sd;
      var t = sd.text();
      var bookings = [];
      var re = /\b([A-Z0-9]{8,10})\b/g;
      var matches = [];
      var m;
      while ((m = re.exec(t)) !== null) {
        if (/[A-Z]/.test(m[1]) && /[0-9]/.test(m[1])) {
          matches.push({ code: m[1], index: m.index });
        }
      }
      var seen = {};
      for (var i = 0; i < matches.length; i++) {
        var code = matches[i].code;
        if (seen[code]) continue;
        seen[code] = true;
        var start = matches[i].index;
        var end = (i + 1 < matches.length) ? matches[i + 1].index : Math.min(t.length, start + 600);
        var seg = t.substring(start, end);
        var b = { bookingNumber: code };
        var dm = seg.match(/(\d{1,2}[\/-]\d{1,2}[\/-]\d{4}|\d{4}-\d{2}-\d{2}|\d{1,2}\s+[A-Za-z]{3,9}\s+\d{4})/g);
        if (dm && dm.length > 0) b.departureDate = dm[dm.length - 1];
        var sm = seg.match(/(Completed|Upcoming|Confirmed|Cancelled|已完成|即將出發|已確認|已取消|候補中)/i);
        if (sm) b.status = sm[1];
        var vm = seg.match(/(Star Navigator|Genting Dream|探索星號|雲頂夢號)/i);
        if (vm) b.vessel = vm[1];
        var pm = seg.match(/(Keelung|Kaohsiung|Singapore|Port Klang|基隆|高雄|新加坡|巴生港)/i);
        if (pm) b.departingPort = pm[1];
        var im = seg.match(/((?:探索星號|雲頂夢號)[^\n]{0,60}|\d+\s*晚[^\n]{0,60}|\d+N[^\n]{0,80})/);
        if (im) b.itinerary = sd.norm(im[1]);
        bookings.push(b);
      }
      return JSON.stringify(bookings);
    })();
    """#

    /// 把已儲存帳號填入官方登入頁的會員編號與 PIN 欄位。
    /// 只填欄位，不點登入、不碰驗證；驗證與送出由使用者自己完成。
    static func fillLoginFields(membershipID: String, pin: String) -> String {
        let idJSON = jsonString(membershipID)
        let pinJSON = jsonString(pin)
        return library + """
        (function () {
          var sd = window.__sd;
          var memberID = \(idJSON);
          var pin = \(pinJSON);
          function fieldLabel(input) {
            var text = (input.getAttribute("placeholder") || "") + " " +
                       (input.getAttribute("aria-label") || "") + " " +
                       (input.name || "") + " " + (input.id || "");
            var wrap = input.parentElement;
            for (var i = 0; i < 4 && wrap; i++) {
              text += " " + (wrap.innerText || "").substring(0, 60);
              wrap = wrap.parentElement;
            }
            return text;
          }
          function setValue(input, value) {
            var proto = Object.getPrototypeOf(input);
            var descriptor = Object.getOwnPropertyDescriptor(proto, "value") ||
                             Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, "value");
            if (descriptor && descriptor.set) descriptor.set.call(input, value);
            else input.value = value;
            input.dispatchEvent(new Event("input", { bubbles: true }));
            input.dispatchEvent(new Event("change", { bubbles: true }));
          }
          var inputs = document.querySelectorAll("input");
          var idField = null, pinField = null;
          for (var i = 0; i < inputs.length; i++) {
            var type = (inputs[i].getAttribute("type") || "text").toLowerCase();
            if (type === "hidden" || type === "checkbox" || type === "submit") continue;
            var label = fieldLabel(inputs[i]);
            if (!pinField && (type === "password" || /密碼|PIN|Password/i.test(label))) {
              pinField = inputs[i];
            } else if (!idField && /會員編號|Membership/i.test(label)) {
              idField = inputs[i];
            }
          }
          if (!idField) {
            for (var j = 0; j < inputs.length; j++) {
              var t = (inputs[j].getAttribute("type") || "text").toLowerCase();
              if ((t === "text" || t === "tel" || t === "number") && inputs[j] !== pinField) {
                idField = inputs[j];
                break;
              }
            }
          }
          var idFilled = false, pinFilled = false;
          if (idField) { setValue(idField, memberID); idFilled = idField.value === memberID; }
          if (pinField) { setValue(pinField, pin); pinFilled = pinField.value === pin; }
          return JSON.stringify({ ok: idFilled && pinFilled,
                                  idFilled: idFilled, pinFilled: pinFilled });
        })();
        """
    }


    static var listPortsStart: String {
        return #"""
(function () {
  window.__sdPortsResult = null;
  var API = "https://backend-prd.b2m.stardreamcruises.com";
  function cookie(n){var a=document.cookie.split(";");for(var i=0;i<a.length;i++){var p=a[i].trim();if(p.indexOf(n+"=")===0)return decodeURIComponent(p.slice(n.length+1));}return null;}
  var token = cookie("SDC-WEB-TOKEN");
  var headers = { Accept: "application/json", timezone: "Asia/Taipei" };
  if (token) headers.Authorization = "Bearer " + token;
  fetch(API + "/customers/list/port?lang=hant&page=1&limit=100", { headers: headers })
    .then(function(r){ return r.json(); })
    .then(function(j){
      var items = Array.isArray(j) ? j : ((j.data && (j.data.items || j.data)) || j.items || []);
      if (!Array.isArray(items)) items = [];
      var names = items.map(function(p){
        return p.traditional_chinese_name || p.name || p.english_name || p.port_name || p.port_code || "";
      }).filter(function(x){ return x; });
      window.__sdPortsResult = JSON.stringify(names);
    })
    .catch(function(){ window.__sdPortsResult = "[]"; });
  return JSON.stringify({ ok: true });
})()
"""#
    }
    static var listPortsPoll: String {
        return "(function(){ return JSON.stringify({ done: window.__sdPortsResult !== null && window.__sdPortsResult !== undefined, result: window.__sdPortsResult || null }); })()"
    }

    // MARK: - 快速掃描（直接打官方資料接口，2026-12-13 由網站 JS 查證）

    /// 啟動快速掃描：非同步 fetch 官方 API，結果存 window.__sdFastResult，
    /// 進度存 window.__sdFastProgress，Swift 端輪詢 fastScanPoll。
    /// configJSON: {"ports":[{"raw":"Keelung","patterns":[...]}],"passengers":2,"months":3}
    static func fastScanStart(configJSON: String) -> String {
        return #"""
(function () {
  var cfg = \#(configJSON);
  window.__sdFastResult = null;
  window.__sdFastProgress = "快速掃描準備中…";
  window.__sdFastCancel = false;
  var API = "https://backend-prd.b2m.stardreamcruises.com";
  var errors = [];
  var debug = { tokenFound: false, ports: 0, itineraries: {}, dates: {}, cabinItems: 0, missingCredits: 0, firstCabinKeys: [], attempts: [] };
  function err(m) { if (errors.length < 20) errors.push(String(m).slice(0, 200)); }
  function cookie(name) {
    var parts = document.cookie.split(";");
    for (var i = 0; i < parts.length; i++) {
      var p = parts[i].trim();
      if (p.indexOf(name + "=") === 0) return decodeURIComponent(p.slice(name.length + 1));
    }
    return null;
  }
  function setCookie(name, value) {
    document.cookie = name + "=" + encodeURIComponent(value) + "; domain=.stardreamcruises.com; path=/";
  }
  var token = cookie("SDC-WEB-TOKEN");
  debug.tokenFound = !!token;
  var refreshPromise = null;
  function refresh() {
    if (refreshPromise) return refreshPromise;
    var rt = cookie("SDC-WEB-REFRESH-TOKEN");
    if (!rt) return Promise.resolve(false);
    refreshPromise = fetch(API + "/auth/customer/refresh", {
      headers: { Authorization: "Bearer " + rt, timezone: tz() }
    }).then(function (r) { return r.json(); }).then(function (j) {
      var d = (j && j.data) || j || {};
      if (d.accessToken) {
        token = d.accessToken;
        setCookie("SDC-WEB-TOKEN", d.accessToken);
        if (d.refreshToken) setCookie("SDC-WEB-REFRESH-TOKEN", d.refreshToken);
        return true;
      }
      return false;
    }).catch(function () { return false; });
    return refreshPromise;
  }
  function tz() {
    try { return Intl.DateTimeFormat().resolvedOptions().timeZone || "Asia/Taipei"; }
    catch (e) { return "Asia/Taipei"; }
  }
  function qs(params) {
    var out = [];
    for (var k in params) {
      if (params[k] === undefined || params[k] === null || params[k] === "") continue;
      out.push(encodeURIComponent(k) + "=" + encodeURIComponent(params[k]));
    }
    return out.length ? "?" + out.join("&") : "";
  }
  function fetchJSON(path, params, retried) {
    var headers = { timezone: tz(), Accept: "application/json" };
    if (token) headers.Authorization = "Bearer " + token;
    return fetch(API + path + qs(params), { headers: headers }).then(function (r) {
      if (r.status === 401 && !retried) {
        return refresh().then(function (ok) {
          if (ok) return fetchJSON(path, params, true);
          throw new Error(path + " 401");
        });
      }
      if (!r.ok) throw new Error(path + " HTTP " + r.status);
      return r.json();
    });
  }
  function itemsOf(j) {
    if (!j) return [];
    if (Array.isArray(j)) return j;
    if (Array.isArray(j.items)) return j.items;
    if (Array.isArray(j.results)) return j.results;
    var d = j.data;
    if (Array.isArray(d)) return d;
    if (d && Array.isArray(d.items)) return d.items;
    if (d && Array.isArray(d.results)) return d.results;
    if (d && Array.isArray(d.data)) return d.data;
    return [];
  }
  function metaOf(j) {
    if (!j) return {};
    if (j.meta) return j.meta;
    if (j.data && j.data.meta) return j.data.meta;
    return {};
  }
  function fetchAllPages(path, params) {
    var all = [];
    function sig(items) {
      return items.map(function (it) {
        return (it && typeof it === "object") ? String(it.id !== undefined ? it.id : JSON.stringify(it).slice(0, 80)) : String(it);
      }).join(",");
    }
    function next(page, prevSig) {
      var p = {};
      for (var k in params) p[k] = params[k];
      p.page = page;
      p.limit = 100;
      return fetchJSON(path, p).then(function (j) {
        var items = itemsOf(j);
        var pageObj = (j && j.data && !Array.isArray(j.data)) ? j.data : j;
        if (pageObj && pageObj.total_port_charge !== undefined) all.__totalPortCharge = pageObj.total_port_charge;
        if (pageObj && pageObj.currency) all.__currency = pageObj.currency;
        if (pageObj) { all.__meta = pageObj; all.__raw = j; }
        var s = sig(items);
        if (!items.length || s === prevSig) return all;
        all = all.concat(items);
        // 保留 page-level 欄位（concat 會遺失自訂屬性）
        if (pageObj && pageObj.total_port_charge !== undefined) all.__totalPortCharge = pageObj.total_port_charge;
        if (pageObj && pageObj.currency) all.__currency = pageObj.currency;
        if (pageObj) { all.__meta = pageObj; all.__raw = j; }
        var meta = metaOf(j);
        var total = parseInt(meta.totalPages || meta.total_pages || 0, 10) || 0;
        if (page >= 20) return all;
        if (total && page >= total) return all;
        if (!total && items.length < 10) return all;
        return next(page + 1, s);
      });
    }
    return next(1, null);
  }
  function strFields(obj) {
    var out = [];
    if (!obj || typeof obj !== "object") return out;
    for (var k in obj) {
      var v = obj[k];
      if (typeof v === "string" || typeof v === "number") out.push(String(v));
    }
    return out;
  }
  function pickName(obj, keys) {
    for (var i = 0; i < keys.length; i++) {
      var v = obj && obj[keys[i]];
      if (typeof v === "string" && v.trim()) return v.trim();
    }
    return null;
  }
  var ZH = ["traditional_chinese_name", "hant_name", "tc_name", "name_zh_tw", "zh_tw_name", "traditional_chinese_port_name", "traditional_chinese_cabin_name"];
  var EN = ["english_name", "en_name", "name", "port_name", "cabin_name"];
  function pool(tasks, limit, fn) {
    return new Promise(function (resolve) {
      var idx = 0, active = 0, done = 0;
      if (!tasks.length) { resolve(); return; }
      function next() {
        while (active < limit && idx < tasks.length) {
          if (window.__sdFastCancel) { resolve(); return; }
          var t = tasks[idx++];
          active++;
          Promise.resolve().then(function () { return fn(t); }).catch(function (e) { err(e && e.message || e); })
            .then(function () {
              active--; done++;
              if (done >= tasks.length) resolve(); else next();
            });
        }
      }
      next();
    });
  }
  function normDate(s) {
    var m = String(s).match(/(\d{4})[-/](\d{1,2})[-/](\d{1,2})/);
    if (!m) return null;
    function pad(n) { return (n.length < 2 ? "0" : "") + n; }
    return m[1] + "-" + pad(m[2]) + "-" + pad(m[3]);
  }
  function datesOf(items) {
    var out = [];
    items.forEach(function (it) {
      if (typeof it === "string") { var d = normDate(it); if (d) out.push(d); return; }
      if (it && typeof it === "object") {
        var v = it.departure_date || it.date || it.departureDate || it.value || it.name;
        var d2 = v && normDate(v);
        if (d2) out.push(d2);
      }
    });
    return out;
  }
  function collectFields(obj, prefix, depth, acc) {
    if (!obj || typeof obj !== "object" || depth > 3) return acc;
    for (var k in obj) {
      var v = obj[k];
      var key = prefix ? prefix + "." + k : k;
      if (v && typeof v === "object" && !Array.isArray(v)) collectFields(v, key, depth + 1, acc);
      else acc.push({ key: key, leaf: k, value: v });
    }
    return acc;
  }
  function parseCabin(item) {
    var fields = collectFields(item, "", 0, []);
    if (!debug.firstCabinKeys.length) debug.firstCabinKeys = fields.map(function (f) { return f.key; }).slice(0, 40);
    var name = pickName(item, ZH.concat(EN)) || pickName(item.cabin || {}, ZH.concat(EN));
    var credits = null;
    var exact = ["cabin_fare", "cabin_credit", "cabin_credits", "credits", "redeem_credit", "redeem_credits", "points_required", "cabin_credits_required", "allotment_credit", "fare_credit", "credit", "required_credit", "credit_required"];
    var i, f;
    for (i = 0; i < fields.length && credits === null; i++) {
      f = fields[i];
      if (exact.indexOf(f.leaf.toLowerCase()) !== -1 && isFinite(parseFloat(f.value))) credits = parseFloat(f.value);
    }
    for (i = 0; i < fields.length && credits === null; i++) {
      f = fields[i];
      if (/credit|point|redeem/i.test(f.leaf) && !/id$/i.test(f.leaf) && isFinite(parseFloat(f.value)) && typeof f.value !== "boolean") credits = parseFloat(f.value);
    }
    var portCharge = null, currency = null;
    for (i = 0; i < fields.length; i++) {
      f = fields[i];
      if (portCharge === null && /port.*charge|charge.*port/i.test(f.leaf) && isFinite(parseFloat(f.value))) portCharge = parseFloat(f.value);
      if (!currency && /^currency(_code)?$/i.test(f.leaf) && typeof f.value === "string") currency = f.value;
    }
    var offset = null, offsetCredits = null;
    for (i = 0; i < fields.length; i++) {
      f = fields[i];
      if (/port_charge_mode/.test(f.key)) {
        if (offset === null) offset = false;
        if (/rwcc_points|cabin_credit/.test(f.leaf) && isFinite(parseFloat(f.value))) {
          offset = true; offsetCredits = parseFloat(f.value);
        }
      }
    }
    function fieldVal(re) {
      for (var i = 0; i < fields.length; i++) {
        if (re.test(fields[i].leaf)) return fields[i].value;
      }
      return null;
    }
    return { cabinType: name || "客房", cabinCredits: credits, totalPortChargesTWD: portCharge, currency: currency, portOffset: offset, portOffsetCredits: offsetCredits,
      allotmentId: item.id !== undefined ? item.id : fieldVal(/^cabin_allotment_id$/i),
      gratuityChargeId: fieldVal(/^gratuity_charge_id$/i) };
  }

  function deepVal(obj, key, depth) {
    if (!obj || typeof obj !== "object" || depth > 6) return null;
    if (obj[key] !== undefined && obj[key] !== null) return obj[key];
    for (var k in obj) { var v = deepVal(obj[k], key, depth + 1); if (v !== null) return v; }
    return null;
  }
  var offers = [];
  var checked = 0;
  var today = new Date(); today.setHours(0, 0, 0, 0);
  var limitDate = new Date(today.getTime());
  limitDate.setMonth(limitDate.getMonth() + Math.max(1, cfg.months || 3));

  function run() {
    window.__sdFastProgress = "快速掃描：讀取港口…";
    return fetchAllPages("/customers/list/port", { lang: "hant" }).then(function (ports) {
      debug.ports = ports.length;
      var selected = [];
      cfg.ports.forEach(function (want) {
        var found = null;
        ports.forEach(function (p) {
          if (found) return;
          var hay = strFields(p).join("|");
          for (var i = 0; i < want.patterns.length; i++) {
            if (hay.indexOf(want.patterns[i]) !== -1) { found = p; break; }
          }
        });
        if (found) {
          selected.push({ raw: want.raw, id: found.id, code: found.port_code || found.code || "" });
        } else if (want.raw === "Keelung") selected.push({ raw: want.raw, id: 12, code: "KEL" });
        else if (want.raw === "Kaohsiung") selected.push({ raw: want.raw, id: 13, code: "KHH" });
        else err("找不到港口 " + want.raw);
      });
      debug.selectedPorts = selected.map(function (s) { return s.raw + ":" + s.id + "-" + s.code; });
      return pool(selected, 2, function (port) { return scanPort(port); });
    }).then(function () {
      var seen = {}, uniq = [];
      offers.forEach(function (o) {
        var k = [o.port, o.itinerary, o.departureDate, o.cabinType].join("|");
        if (!seen[k]) { seen[k] = 1; uniq.push(o); }
      });
      window.__sdFastProgress = "快速掃描完成";
      window.__sdFastResult = JSON.stringify({ offers: uniq, checked: checked, errors: errors, debug: debug, cancelled: !!window.__sdFastCancel });
    }).catch(function (e) {
      err(e && e.message || e);
      window.__sdFastResult = JSON.stringify({ offers: offers, checked: checked, errors: errors, debug: debug, cancelled: !!window.__sdFastCancel });
    });
  }

  function scanPort(port) {
    window.__sdFastProgress = "快速掃描：" + port.raw + " 行程…";
    var attempts = [
      { lang: "hant", port_id: port.id }
    ];
    function tryAttempt(i, acc) {
      if (i >= attempts.length) return Promise.resolve(acc);
      return fetchAllPages("/customers/list/itinerary", attempts[i]).then(function (items) {
        debug.attempts.push(port.raw + " itinerary#" + i + "=" + items.length);
        return tryAttempt(i + 1, acc.concat(items));
      }).catch(function (e) { err(e.message || e); return tryAttempt(i + 1, acc); });
    }
    return tryAttempt(0, []).then(function (zhItems) {
      // 英文名對照（itinerary_name 可能要英文）
      return fetchAllPages("/customers/list/itinerary", { lang: "en", port_id: port.id })
        .catch(function () { return []; })
        .then(function (enItems) {
          var enById = {};
          enItems.forEach(function (it) { if (it.id !== undefined) enById[it.id] = pickName(it, EN); });
          var itineraries = zhItems.map(function (it, idx) {
            return {
              zh: pickName(it, ZH) || pickName(it, EN),
              en: (it.id !== undefined && enById[it.id]) || (enItems[idx] && pickName(enItems[idx], EN)) || null
            };
          }).filter(function (x) { return x.zh || x.en; });
          // 去重
          var seen = {}, uniq = [];
          itineraries.forEach(function (x) {
            var k = x.zh || x.en;
            if (!seen[k]) { seen[k] = 1; uniq.push(x); }
          });
          debug.itineraries[port.raw] = uniq.length;
          return pool(uniq, 1, function (itin) { return scanItinerary(port, itin); });
        });
    });
  }

  function scanItinerary(port, itin) {
    var names = [];
    if (itin.zh) names.push(itin.zh);
    if (itin.en && names.indexOf(itin.en) === -1) names.push(itin.en);
    function tryName(i, acc, bestName) {
      if (i >= names.length) return Promise.resolve({ name: bestName || names[0], dates: acc });
      return fetchAllPages("/customers/list/departure-date", {
        departure_port: port.id, itinerary_name: names[i], lang: "hant"
      }).then(function (items) {
        var dates = datesOf(items);
        debug.attempts.push(port.raw + "/" + names[i] + " dates=" + dates.length);
        var merged = acc.slice();
        dates.forEach(function (d) { if (merged.indexOf(d) === -1) merged.push(d); });
        return tryName(i + 1, merged, dates.length ? names[i] : bestName);
      }).catch(function (e) { err(e.message || e); return tryName(i + 1, acc, bestName); });
    }
    return tryName(0, [], null).then(function (res) {
      var dates = res.dates.filter(function (d) {
        var t = new Date(d + "T00:00:00");
        return t >= today && t <= limitDate;
      }).sort();
      debug.dates[port.raw + "/" + (itin.zh || itin.en)] = dates.length;
      window.__sdFastProgress = "快速掃描：" + port.raw + "｜" + (itin.zh || itin.en) + "｜" + dates.length + " 個日期";
      var emptyDates = [];
      function queryDate(date, name) {
        return fetchAllPages("/customers/cabin-allotment", {
          itinerary_name: name, departure_date: date,
          departure_port: port.id, pax: cfg.passengers, lang: "hant"
        });
      }
      return pool(dates, 1, function (date) {
        if (window.__sdFastCancel) return Promise.resolve();
        checked++;
        return new Promise(function (r) { setTimeout(r, 250); })
          .then(function () { return queryDate(date, res.name); }).then(function (items) {
          if (!items.length) emptyDates.push(date);
          debug.cabinItems += items.length;
          items.forEach(function (item) {
            var c = parseCabin(item);
            if (c.cabinCredits === null) debug.missingCredits++;
            offers.push({
              port: port.raw,
              itinerary: itin.zh || itin.en,
              departureDate: date,
              cabinType: c.cabinType,
              cabinCredits: c.cabinCredits === null ? 0 : Math.round(c.cabinCredits),
              totalPortChargesTWD: c.totalPortChargesTWD !== null ? Math.round(c.totalPortChargesTWD) : (items.__totalPortCharge !== undefined && isFinite(parseFloat(items.__totalPortCharge)) ? Math.round(parseFloat(items.__totalPortCharge)) : null),
              currency: c.currency || items.__currency || null, portOffset: c.portOffset, portOffsetCredits: c.portOffsetCredits === null ? null : Math.round(c.portOffsetCredits),
              allotmentId: c.allotmentId, gratuityChargeId: c.gratuityChargeId,
              itineraryId: deepVal(items.__raw, "itinerary_id", 0),
              forexId: deepVal(items.__raw, "forex_conversion_item_id", 0),
              nonMemberSurchargeId: deepVal(items.__raw, "non_member_surcharge_id", 0),
              recordUpdatedTime: deepVal(items.__raw, "record_updated_time", 0) || deepVal(items.__raw, "recordUpdatedTime", 0)
            });
          });
          window.__sdFastProgress = "快速掃描中：已查 " + checked + " 個航次，找到 " + offers.length + " 間房";
        }).catch(function (e) { err(e.message || e); emptyDates.push(date); });
      }).then(function () {
        // 空結果逐一重查（可能被限流或名稱語言不符），中英文名都試
        var names = [];
        if (itin.zh) names.push(itin.zh);
        if (itin.en && names.indexOf(itin.en) === -1) names.push(itin.en);
        return pool(emptyDates, 1, function (date) {
          if (window.__sdFastCancel) return Promise.resolve();
          function tryName(i) {
            if (i >= names.length) return Promise.resolve();
            return new Promise(function (r) { setTimeout(r, 350); })
              .then(function () { return queryDate(date, names[i]); })
              .then(function (items) {
                if (!items.length) return tryName(i + 1);
                debug.cabinItems += items.length;
                items.forEach(function (item) {
                  var c = parseCabin(item);
                  offers.push({
                    port: port.raw, itinerary: itin.zh || itin.en, departureDate: date,
                    cabinType: c.cabinType,
                    cabinCredits: c.cabinCredits === null ? 0 : Math.round(c.cabinCredits),
                    totalPortChargesTWD: c.totalPortChargesTWD !== null ? Math.round(c.totalPortChargesTWD) : (items.__totalPortCharge !== undefined && isFinite(parseFloat(items.__totalPortCharge)) ? Math.round(parseFloat(items.__totalPortCharge)) : null),
                    currency: c.currency || items.__currency || null,
                    portOffset: c.portOffset,
                    portOffsetCredits: c.portOffsetCredits === null ? null : Math.round(c.portOffsetCredits),
                    allotmentId: c.allotmentId, gratuityChargeId: c.gratuityChargeId,
                    itineraryId: deepVal(items.__raw, "itinerary_id", 0),
                    forexId: deepVal(items.__raw, "forex_conversion_item_id", 0),
                    nonMemberSurchargeId: deepVal(items.__raw, "non_member_surcharge_id", 0),
                    recordUpdatedTime: deepVal(items.__raw, "record_updated_time", 0) || deepVal(items.__raw, "recordUpdatedTime", 0)
                  });
                });
              }).catch(function () { return tryName(i + 1); });
          }
          return tryName(0);
        });
      });
    });
  }

  run();
  return JSON.stringify({ ok: true, started: true });
})();

"""#
    }


    /// 查港務費抵扣：先重新撈該航次參數，建草稿讀 port_charge_mode，讀完取消。
    static func checkPortOffset(offerJSON: String) -> String {
        return #"""
        (function () {
          var offer = \#(offerJSON);
          var API = "https://backend-prd.b2m.stardreamcruises.com";
          function cookie(name) {
            var m = document.cookie.match(new RegExp("(?:^|; )" + name + "=([^;]*)"));
            return m ? decodeURIComponent(m[1]) : "";
          }
          var token = cookie("SDC-WEB-TOKEN");
          function headers() {
            var h = { timezone: Intl.DateTimeFormat().resolvedOptions().timeZone, "Content-Type": "application/json", Accept: "application/json" };
            if (token) h.Authorization = "Bearer " + token;
            return h;
          }
          function req(method, path, body) {
            return fetch(API + path, { method: method, headers: headers(), body: body ? JSON.stringify(body) : undefined })
              .then(function (r) { return r.json().catch(function () { return {}; }).then(function (j) { return { status: r.status, body: j }; }); });
          }
          function deepVal(obj, key, depth) {
            if (!obj || typeof obj !== "object" || depth > 7) return null;
            if (obj[key] !== undefined && obj[key] !== null) return obj[key];
            for (var k in obj) { var v = deepVal(obj[k], key, depth + 1); if (v !== null) return v; }
            return null;
          }
          function extract(obj) {
            var found = null;
            (function walk(o, depth) {
              if (!o || typeof o !== "object" || depth > 7 || found) return;
              if (o.port_charge_mode) { found = o.port_charge_mode; return; }
              for (var k in o) walk(o[k], depth + 1);
            })(obj, 0);
            return found;
          }
          window.__sdOffsetResult = null;
          function draft(payload) {
            return req("POST", "/customers/v2/booking/draft", payload).then(function (res) {
              var data = res.body && (res.body.data || res.body);
              var bookingId = data && (data.booking_id || data.id);
              function finish(result) {
                if (bookingId) {
                  req("POST", "/customers/booking/cancel/" + bookingId).then(function () {
                    window.__sdOffsetResult = JSON.stringify(result);
                  }).catch(function () { window.__sdOffsetResult = JSON.stringify(result); });
                } else window.__sdOffsetResult = JSON.stringify(result);
              }
              var mode = extract(res.body);
              if (mode) finish({ ok: true, mode: mode, draftStatus: res.status });
              else if (bookingId) {
                req("GET", "/customers/booking/" + bookingId + "?transaction_type=ORIGINAL").then(function (res2) {
                  var mode2 = extract(res2.body);
                  finish({ ok: !!mode2, mode: mode2, draftStatus: res.status,
                           message: mode2 ? null : "草稿已建但讀不到付款方式" });
                }).catch(function (e) { finish({ ok: false, error: String(e), draftStatus: res.status }); });
              } else {
                finish({ ok: false, draftStatus: res.status,
                         message: (res.body && (res.body.message || res.body.error || res.body.code)) || "草稿建立失敗" });
              }
            });
          }
          // 先重新撈港口與該日期航次參數（日期先、行程後，跟官方順序一致）
          req("GET", "/customers/list/port?lang=hant&page=1&limit=100").then(function (pres) {
            var ports = deepVal(pres.body, "items", 0) || [];
            var portId = null;
            var want = offer.port || "";
            var aliases = { "基隆": ["基隆","Keelung","KEL"], "高雄": ["高雄","Kaohsiung","KHH"],
                            "新加坡": ["新加坡","Singapore","SIN"], "巴生港": ["巴生","Port Klang","KUL"] };
            var pats = aliases[want] || [want];
            ports.forEach(function (pp) {
              var hay = JSON.stringify(pp);
              pats.forEach(function (pat) { if (hay.indexOf(pat) !== -1) portId = pp.id; });
            });
            var qs = "?itinerary_name=" + encodeURIComponent(offer.itinerary || "") +
                     "&departure_date=" + encodeURIComponent(offer.departureDate || "") +
                     (portId ? "&departure_port=" + portId : "") +
                     "&pax=" + (offer.passengers || 2) + "&lang=hant&page=1&limit=100";
            return req("GET", "/customers/cabin-allotment" + qs);
          }).then(function (cres) {
            var raw = cres.body;
            var payload = {
              cabin_allotment_id: offer.allotmentId,
              customer_pax: offer.passengers,
              record_updated_time: deepVal(raw, "record_updated_time", 0) || offer.recordUpdatedTime,
              forex_conversion_item_id: deepVal(raw, "forex_conversion_item_id", 0) || offer.forexId,
              gratuity_charge_id: offer.gratuityChargeId || deepVal(raw, "gratuity_charge_id", 0),
              non_member_surcharge_id: deepVal(raw, "non_member_surcharge_id", 0) || offer.nonMemberSurchargeId,
              itinerary_id: deepVal(raw, "itinerary_id", 0) || offer.itineraryId
            };
            return draft(payload);
          }).catch(function (e) {
            window.__sdOffsetResult = JSON.stringify({ ok: false, error: String(e) });
          });
          return JSON.stringify({ ok: true, started: true });
        })();
        """#
    }

    static let checkPortOffsetPoll = #"""
    JSON.stringify({ done: !!window.__sdOffsetResult, result: window.__sdOffsetResult || null });
    """#

    static let fastScanPoll = #"""
    JSON.stringify({
      done: !!window.__sdFastResult,
      progress: window.__sdFastProgress || "",
      result: window.__sdFastResult || null
    });
    """#

    static let fastScanCancel = #"""
    (function () { window.__sdFastCancel = true; return JSON.stringify({ ok: true }); })();
    """#

    // MARK: - JSON 字串工具（把 Swift 字串安全嵌入 JS）

    private static func jsonString(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let text = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return String(text.dropFirst().dropLast())
    }

    private static func jsonArray(_ values: [String]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: values),
              let text = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return text
    }

    /// API 查付款方式（與安卓 v2.2 相同）：建草稿讀 port_charge_mode，查完取消，不跳官網。
    static func paymentPageCheck(offerJSON: String) -> String {
        return #"""
(function(){
 var offer=\#(offerJSON);
 window.__sdPayResult=null; window.__sdPayStep="開始";
 var API="https://backend-prd.b2m.stardreamcruises.com";
 function cookie(n){var a=document.cookie.split(";");for(var i=0;i<a.length;i++){var p=a[i].trim();if(p.indexOf(n+"=")===0)return decodeURIComponent(p.slice(n.length+1));}return null;}
 function setCookie(n,v){document.cookie=n+"="+encodeURIComponent(v)+"; domain=.stardreamcruises.com; path=/";}
 var token=cookie("SDC-WEB-TOKEN");
 function tz(){try{return Intl.DateTimeFormat().resolvedOptions().timeZone||"Asia/Taipei";}catch(e){return "Asia/Taipei";}}
 function refresh(){var rt=cookie("SDC-WEB-REFRESH-TOKEN");if(!rt)return Promise.resolve(false);
  return fetch(API+"/auth/customer/refresh",{headers:{Authorization:"Bearer "+rt,timezone:tz()}}).then(function(r){return r.json();}).then(function(j){var d=(j&&j.data)||j||{};if(d.accessToken){token=d.accessToken;setCookie("SDC-WEB-TOKEN",d.accessToken);if(d.refreshToken)setCookie("SDC-WEB-REFRESH-TOKEN",d.refreshToken);return true;}return false;}).catch(function(){return false;});}
 function req(method,path,body,retried){
  var h={Accept:"application/json",timezone:tz()}; if(token)h.Authorization="Bearer "+token;
  var opt={method:method,headers:h};
  if(body!==undefined){h["Content-Type"]="application/json";opt.body=JSON.stringify(body);}
  return fetch(API+path,opt).then(function(r){
   return r.text().then(function(t){var j=null;try{j=JSON.parse(t);}catch(e){}
    if(r.status===401&&!retried)return refresh().then(function(ok){if(ok)return req(method,path,body,true);throw new Error("登入已過期，請重新登入");});
    if(!r.ok){var msg=(j&&(j.message||j.code))||t.slice(0,120);throw new Error(path+" HTTP "+r.status+" "+msg);}
    return j;});});}
 function itemsOf(j){if(!j)return[];if(Array.isArray(j))return j;if(Array.isArray(j.items))return j.items;var d=j.data;if(Array.isArray(d))return d;if(d&&Array.isArray(d.items))return d.items;return[];}
 function deepVal(o,key,depth){if(!o||typeof o!=="object"||depth>7)return null;if(o[key]!==undefined&&o[key]!==null)return o[key];for(var k in o){var v=deepVal(o[k],key,depth+1);if(v!==null)return v;}return null;}
 function findMode(o,depth){if(!o||typeof o!=="object"||depth>7)return null;
  if(o.port_charge_mode&&typeof o.port_charge_mode==="object")return o.port_charge_mode;
  for(var k in o){var v=findMode(o[k],depth+1);if(v)return v;}return null;}
 function qs(p){var out=[];for(var k in p){if(p[k]===undefined||p[k]===null||p[k]==="")continue;out.push(encodeURIComponent(k)+"="+encodeURIComponent(p[k]));}return out.length?"?"+out.join("&"):"";}
 var bookingId=null, cancelId=null;
 function pad(n){return (n<10?"0":"")+n;}
 function fmtNow(){return new Date().toISOString();}
 function sleep(ms){return new Promise(function(r){setTimeout(r,ms);});}
 async function run(){
  if(!token)throw new Error("請先登入");
  window.__sdPayStep="讀取港口";
  var ports=itemsOf(await req("GET","/customers/list/port"+qs({lang:"hant",page:1,limit:100})));
  var groups=[["基隆","Keelung","KEL"],["高雄","Kaohsiung","KHH"],["新加坡","Singapore","SIN","SGSIN"],["巴生港","Port Klang","KUL","MYKUL"],["香港","Hong Kong","HKG"]];
  var want=[offer.port,offer.rawPort].filter(Boolean);
  var pats=want.slice();
  for(var g=0;g<groups.length;g++){var hit=false;
   for(var w=0;w<want.length;w++)for(var a=0;a<groups[g].length;a++)
    if(String(want[w]).toLowerCase().indexOf(groups[g][a].toLowerCase())!==-1||groups[g][a].toLowerCase().indexOf(String(want[w]).toLowerCase())!==-1)hit=true;
   if(hit)pats=pats.concat(groups[g]);}
  var port=null;
  for(var i=0;i<ports.length&&!port;i++){var hay=JSON.stringify(ports[i]).toLowerCase();
   for(var j=0;j<pats.length;j++)if(pats[j]&&hay.indexOf(String(pats[j]).toLowerCase())!==-1){port=ports[i];break;}}
  if(!port)throw new Error("找不到港口（"+want.join("/")+"）");
  window.__sdPayStep="讀取房間";
  var portIds=[port.id,port.port_id,port.code,port.port_code].filter(function(x){return x!==undefined&&x!==null&&x!=="";});
  var itinNames=[offer.itinerary,null];
  var page=null,items=[];
  for(var pi=0;pi<portIds.length&&!items.length;pi++)
   for(var ii=0;ii<itinNames.length&&!items.length;ii++)
    for(var li=0;li<2&&!items.length;li++){
     try{var pg=await req("GET","/customers/cabin-allotment"+qs({itinerary_name:itinNames[ii],departure_date:offer.departureDate,departure_port:portIds[pi],pax:1,lang:li?"en":"hant",page:1,limit:100}));
      var its=itemsOf(pg); if(its.length){page=pg;items=its;}}catch(e){}}
  if(!items.length)throw new Error("查不到可訂房間（"+want.join("/")+" "+offer.departureDate+"）");
  var item=items[0];
  for(var c=0;c<items.length;c++){var nm=JSON.stringify(items[c]);if(nm.indexOf("候補")===-1&&nm.indexOf("Standby")===-1){item=items[c];break;}}
  var recordTime=fmtNow();
  window.__sdPayStep="建立草稿";
  var draft=await req("POST","/customers/v2/booking/draft",{
   cabin_allotment_id:item.id,customer_pax:1,record_updated_time:recordTime,
   forex_conversion_item_id:deepVal(page,"forex_conversion_item_id",0),
   gratuity_charge_id:item.gratuity_charge_id||deepVal(item,"gratuity_charge_id",0),
   non_member_surcharge_id:deepVal(page,"non_member_surcharge_id",0),
   itinerary_id:deepVal(page,"itinerary_id",0)});
  bookingId=deepVal(draft,"booking_id",0);
  if(!bookingId)throw new Error("草稿建立失敗");
  cancelId=bookingId;
  var mode=findMode(draft,0);
  // 官方流程：輪詢 check-status 取得正式 id，再 GET /booking/{id} 讀 info
  window.__sdPayStep="等草稿確認";
  var infoId=null;
  for(var k=0;k<30&&!infoId;k++){
   try{var st=await req("GET","/booking/check-status/"+bookingId);
    var sd=(st&&st.data)||st||{}; infoId=sd.id||null;}catch(e){}
   if(!infoId)await sleep(1000);}
  var info=null;
  if(infoId){cancelId=infoId;
   window.__sdPayStep="讀取付款方式";
   try{var det=await req("GET","/booking/"+infoId);info=(det&&det.data)||det;mode=findMode(det,0)||mode;}catch(e){}}
  if(mode)return {ok:true,credit_card:!!mode.credit_card,rwcc_points:!!mode.rwcc_points,genting_points:!!mode.genting_points};
  if(!infoId)throw new Error("草稿確認逾時");
  // 草稿無付款方式才送佔位乘客（官方格式）
  window.__sdPayStep="填乘客資料";
  var prof=null; try{prof=await req("GET","/auth/customer/report");}catch(e){}
  var pd=(prof&&prof.data)||prof||{};
  var full=String(pd.name||"TEST TEST").replace(/\[[^\]]+\]/,"").trim();
  var parts=full.split(/\s+/);
  var dob=String(pd.date_of_birth||"1990-01-01").slice(0,10);
  var gender=(String(pd.gender||"M").toUpperCase()==="F")?"female":"male";
  var resp;
  try{resp=await req("POST","/customers/v2/booking",{
   id:infoId,
   main_passenger:{id:pd.id,first_name:parts[0]||"TEST",last_name:parts.slice(1).join(" ")||"TEST",chinese_name:"",
    date_of_birth:dob,gender:gender,nationality:"SG",
    passport_number:"E1234567A",passport_issuance_date:"2024-01-01",passport_expiry_date:"2034-01-01",
    email:"test@example.com",phone_number:"886912345678",phone_country_code:"TW"},
   emergency_contact:{given_name:"TEST",surname:"TEST",relationship_type:"FRIEND",
    phone_number:"886912345678",phone_country_code:"TW",phone_country_code_number:"886",email:"test@example.com"},
   passenger_list:[],
   cabin_allotment_id:(info&&info.cabin_allotment_id)||item.id,
   customer_pax:(info&&info.customer_pax)||1,
   recordUpdatedTime:recordTime,
   non_member_surcharge_id:deepVal(page,"non_member_surcharge_id",0)});}
  catch(e){throw new Error("乘客資料被擋（"+window.__sdPayStep+"）："+e.message);}
  mode=findMode(resp,0);
  if(!mode){window.__sdPayStep="讀取付款方式";
   try{var d2=await req("GET","/customers/booking/"+infoId+"?transaction_type=Original");mode=findMode(d2,0);}catch(e){}
   if(!mode)try{var d3=await req("GET","/booking/"+infoId);mode=findMode(d3,0);}catch(e){}}
  if(!mode)throw new Error("讀不到付款方式（"+window.__sdPayStep+"）");
  return {ok:true,credit_card:!!mode.credit_card,rwcc_points:!!mode.rwcc_points,genting_points:!!mode.genting_points};
 }
 run().then(function(r){window.__sdPayResult=JSON.stringify(r);})
 .catch(function(e){window.__sdPayResult=JSON.stringify({ok:false,error:String(e&&e.message||e)+"（步驟："+window.__sdPayStep+"）"});})
 .then(function(){if(cancelId)return req("POST","/customers/booking/cancel/"+cancelId).catch(function(){});});
 return JSON.stringify({ok:true,started:true});
})()
"""#
    }

    static let paymentPagePoll = #"""
    JSON.stringify({ done: !!window.__sdPayResult, result: window.__sdPayResult || null, step: window.__sdPayStep || "" });
    """#
}
