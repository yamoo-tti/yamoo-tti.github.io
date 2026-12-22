/* 첫 화면 안내 팝업: 가입 쿠폰 · 콩알금 판매 시간 · 후기 이벤트(관리자에서 켰을 때) — '오늘 하루 보지 않기' */
(function () {
  const { sb, won } = window.YAMOO;
  if (!sb) return;
  const KEY = "keumbi_evt_hide";
  const today = new Date().toDateString();
  try { if (localStorage.getItem(KEY) === today) return; } catch { /* 저장이 막혀 있으면 그냥 보여줌 */ }
  if (new URLSearchParams(location.search).get("p")) return; // 상품 링크로 들어온 손님은 방해하지 않음

  Promise.all([
    sb.from("shop_info").select("signup_coupon,coupon_x,coupon_months,review_event,review_coupon,coupon_min").eq("id", 1).maybeSingle(),
    sb.auth.getSession(),
  ]).then(([{ data }, { data: s }]) => {
    setTimeout(() => show(data || {}, !!(s && s.session)), 1200);
  }, () => {});

  function show(c, loggedIn) {
    if (document.querySelector(".modal:not([hidden]), #searchPanel:not([hidden])")) return; // 다른 창을 보고 있으면 띄우지 않음
    const months = c.coupon_months || 3;
    const signup = !loggedIn && c.signup_coupon > 0 ? c.signup_coupon : 0;
    const review = c.review_event && c.review_coupon > 0 ? c.review_coupon : 0;
    const m = document.createElement("div");
    m.className = "modal evt-modal";
    m.innerHTML = `
      <div class="modal__backdrop" data-evx></div>
      <div class="modal__box evt" role="dialog" aria-modal="true" aria-labelledby="evtTitle">
        <button class="modal__x evt__x" data-evx aria-label="닫기">×</button>
        <div class="evt__top">
          <p class="evt__eyebrow">${signup ? "WELCOME" : "NOTICE"}</p>
          <h2 id="evtTitle">${signup ? `첫 회원가입하면<br><b>${won(signup)}</b> 할인 쿠폰` : `콩알금은<br><b class="is-sm">오전 9시~오후 6시</b>`}</h2>
        </div>
        <div class="evt__body">
          <ul class="evt__info">
            ${signup ? `<li><b>가입 혜택</b><span>가입 즉시 <em>${won(signup)} 쿠폰</em> 자동 지급</span><small>상품 금액 ${won(signup * (c.coupon_x || 20))} 이상 · 골드바·실버바·특가 제외 · ${months}개월 안에 사용</small></li>` : ""}
            <li><b>콩알금 판매 시간</b><span>매일 <em>오전 9시 ~ 오후 6시</em>에만 주문할 수 있어요</span><small>공휴일·매장 휴무일은 쉬어요 · 그 밖의 시간에는 품절로 보여요</small></li>
            ${review ? `<li><b>후기 이벤트</b><span>구매 후기 남기면 <em>${won(review)} 쿠폰</em></span><small>${c.coupon_min ? `상품 금액 ${won(c.coupon_min)} 이상 주문에 사용 · ` : ""}주문 1건당 후기 1개</small></li>` : ""}
          </ul>
          ${signup ? `<button type="button" class="btn btn--dark evt__go" data-evsignup>회원가입하고 쿠폰 받기</button>`
                   : `<a class="btn btn--dark evt__go" href="#bean" data-evx>콩알금 보러 가기</a>`}
          <button type="button" class="evt__hide" data-evhide>오늘 하루 보지 않기</button>
        </div>
      </div>`;
    document.body.appendChild(m);
    document.body.style.overflow = "hidden";
    const close = () => { m.remove(); document.body.style.overflow = document.querySelector(".modal:not([hidden])") ? "hidden" : ""; document.removeEventListener("keydown", esc); };
    const esc = e => { if (e.key === "Escape") close(); };
    document.addEventListener("keydown", esc);
    m.addEventListener("click", e => {
      if (e.target.closest("[data-evhide]")) { try { localStorage.setItem(KEY, today); } catch {} close(); return; }
      if (e.target.closest("[data-evsignup]")) { close(); const b = document.querySelector('#authNav [data-open="signup"]'); if (b) b.click(); return; }
      if (e.target.closest("[data-evx]")) close();
    });
    m.querySelector(".evt__go").focus();
  }
})();
