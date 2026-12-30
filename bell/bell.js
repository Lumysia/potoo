const texts = {
  en: {
    installTitle: "Hear from friends when Potoo is closed",
    installWhy: "Your iPhone can only ring this page once it is on your Home Screen.",
    installShare: "Tap the button beside the address, then Share. In some layouts Share is already in view.",
    installAdd: "Scroll down, choose Add to Home Screen and leave Open as Web App on.",
    installOpen: "Open Potoo Bell from your Home Screen.",
    oldTitle: "This device needs an update",
    oldWhy: "Potoo Bell needs iOS or iPadOS 18.4 or later.",
    askTitle: "Turn on notifications",
    askWhy: "Friends can ring this device through Apple's notification service. Only this device can read what arrives.",
    askButton: "Turn On",
    refused: "Notifications are off. Allow them in Settings > Notifications > Potoo Bell, then open this page again.",
    doneTitle: "Notifications are on",
    doneWhy: "Copy this device's bell address. Whoever has it can ring this device, so share it only where you were asked to.",
    copyButton: "Copy Bell Address",
    copied: "Copied. In Potoo, open Settings > Notifications > When Potoo Is Closed and paste it.",
    renewButton: "New Address",
    renewWhy: "If someone has your address who shouldn't, make a new one. The old one stops working at once.",
    openTitle: "Something new in Potoo",
    openButton: "Open Potoo",
  },
  zh: {
    installTitle: "Potoo 关着也能收到朋友的消息",
    installWhy: "把这个页面添加到主屏幕后，iPhone 才能收到它的通知。",
    installShare: "轻点地址旁边的按钮，再轻点“共享”。有些布局里能直接看到“共享”。",
    installAdd: "向下滑动，选取“添加到主屏幕”，保持“作为网页 App 打开”开启。",
    installOpen: "从主屏幕打开 Potoo Bell。",
    oldTitle: "这台设备需要更新",
    oldWhy: "Potoo Bell 需要 iOS 或 iPadOS 18.4 或更高版本。",
    askTitle: "打开通知",
    askWhy: "朋友会通过 Apple 的通知服务提醒这台设备，内容只有这台设备能看到。",
    askButton: "打开",
    refused: "通知已关闭。请在“设置”>“通知”>“Potoo Bell”中允许通知，再重新打开这个页面。",
    doneTitle: "通知已打开",
    doneWhy: "拷贝这台设备的提醒地址。拿到地址的人都能提醒这台设备，请只发给需要它的地方。",
    copyButton: "拷贝提醒地址",
    copied: "已拷贝。在 Potoo 中打开“设置”>“通知”>“Potoo 关闭时”，再粘贴。",
    renewButton: "新地址",
    renewWhy: "如果地址落到了不该有的人手里，换一个新的。旧地址立刻失效。",
    openTitle: "Potoo 有新消息",
    openButton: "打开 Potoo",
  },
};
const language = navigator.language.startsWith("zh") ? "zh" : "en";
const text = texts[language];
const element = id => document.getElementById(id);
const base64URL = bytes => btoa(String.fromCharCode(...new Uint8Array(bytes))).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
const bytes = text => Uint8Array.from(atob(text.replaceAll("-", "+").replaceAll("_", "/")), character => character.charCodeAt(0));

let signer;

function show(id) {
  for (const section of document.querySelectorAll("section")) section.hidden = section.id !== id;
}

async function newSigner() {
  const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign"]);
  const [open, secret] = await Promise.all([crypto.subtle.exportKey("raw", pair.publicKey), crypto.subtle.exportKey("jwk", pair.privateKey)]);
  return { open: base64URL(open), secret: secret.d };
}

async function subscribe() {
  element("refused").hidden = true;
  try {
    await window.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: bytes(signer.open) });
    localStorage.setItem("signer", JSON.stringify(signer));
    element("copied").textContent = "";
    element("paste").hidden = true;
    show("done");
  } catch {
    show("ask");
    element("refused").hidden = false;
  }
}

async function copy() {
  const subscription = await window.pushManager.getSubscription();
  if (!subscription) return start();
  const address = { url: subscription.endpoint, key: base64URL(subscription.getKey("p256dh")), secret: base64URL(subscription.getKey("auth")), signer: signer.secret };
  await navigator.clipboard.writeText(JSON.stringify(address));
  element("copied").textContent = text.copied;
  element("paste").hidden = false;
}

async function renew() {
  const subscription = await window.pushManager.getSubscription();
  await subscription?.unsubscribe();
  localStorage.removeItem("signer");
  signer = await newSigner();
  await subscribe();
}

async function start() {
  if (location.hash === "#open") {
    show("open");
    location.href = "potoo://home";
    return;
  }
  if (!navigator.standalone) return show("install");
  if (!window.pushManager) return show("old");
  const kept = localStorage.getItem("signer");
  const subscription = await window.pushManager.getSubscription();
  if (kept && subscription) {
    signer = JSON.parse(kept);
    return show("done");
  }
  await subscription?.unsubscribe();
  signer = await newSigner();
  show("ask");
}

document.documentElement.lang = language;
for (const item of document.querySelectorAll("[data-text]")) item.textContent = text[item.dataset.text];
element("allow").addEventListener("click", subscribe);
element("copy").addEventListener("click", copy);
element("renew").addEventListener("click", renew);
addEventListener("hashchange", start);
start();
