import hocVien from './assets/module-icons/v2/light/hoc-vien.svg'
import hocPhi from './assets/module-icons/v2/light/hoc-phi.svg'
import baoCao from './assets/module-icons/v2/light/bao-cao.svg'
import lichLamViecTuan from './assets/module-icons/v2/light/lich-lam-viec-tuan.svg'
import soQuyThuChi from './assets/module-icons/v2/light/so-quy-thu-chi.svg'
import khoHang from './assets/module-icons/v2/light/kho-hang.svg'
import bangDiemDanh from './assets/module-icons/v2/light/bang-diem-danh.svg'
import khachHang from './assets/module-icons/v2/light/khach-hang.svg'
import caiDatCoSo from './assets/module-icons/v2/light/cai-dat-co-so.svg'
import hocVienDark from './assets/module-icons/v2/dark/hoc-vien.svg'
import hocPhiDark from './assets/module-icons/v2/dark/hoc-phi.svg'
import baoCaoDark from './assets/module-icons/v2/dark/bao-cao.svg'
import lichLamViecTuanDark from './assets/module-icons/v2/dark/lich-lam-viec-tuan.svg'
import soQuyThuChiDark from './assets/module-icons/v2/dark/so-quy-thu-chi.svg'
import khoHangDark from './assets/module-icons/v2/dark/kho-hang.svg'
import bangDiemDanhDark from './assets/module-icons/v2/dark/bang-diem-danh.svg'
import khachHangDark from './assets/module-icons/v2/dark/khach-hang.svg'
import caiDatCoSoDark from './assets/module-icons/v2/dark/cai-dat-co-so.svg'

// Approved V2 geometry; variants change primary color only (see provenance.json).
// Static SVG imports preserve the GitHub Pages base without filtering the accent.
export const dashboardModuleIcons = Object.freeze({
  'hoc-vien': hocVien,
  'hoc-phi': hocPhi,
  'bao-cao': baoCao,
  'thoi-khoa-bieu': lichLamViecTuan,
  'nhom-tai-chinh': soQuyThuChi,
  'kho-hang': khoHang,
  'bang-diem-danh': bangDiemDanh,
  'khach-hang-tu-van': khachHang,
  'cai-dat-co-so': caiDatCoSo,
})

const darkDashboardModuleIcons = Object.freeze({
  'hoc-vien': hocVienDark,
  'hoc-phi': hocPhiDark,
  'bao-cao': baoCaoDark,
  'thoi-khoa-bieu': lichLamViecTuanDark,
  'nhom-tai-chinh': soQuyThuChiDark,
  'kho-hang': khoHangDark,
  'bang-diem-danh': bangDiemDanhDark,
  'khach-hang-tu-van': khachHangDark,
  'cai-dat-co-so': caiDatCoSoDark,
})

// Each caller supplies its own effective surface; global UI theme is irrelevant.
export function getDashboardModuleIcon(moduleId, surface) {
  if (surface !== 'light' && surface !== 'dark') return undefined
  return (surface === 'dark' ? darkDashboardModuleIcons : dashboardModuleIcons)[moduleId]
}
