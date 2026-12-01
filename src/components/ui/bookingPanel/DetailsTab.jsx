import React from 'react';
import Button from '../Button';
import CustomSelect from '../CustomSelect';
import Icon from '../../AppIcon';
import { canOpenConsultation } from '../../../utils/consultationLoadError';
import BlockOverlapWarning from '../BlockOverlapWarning';
import { AlertsBlock } from '../../../pages/branch-manager-dashboard/components/calendar/BookingHoverCard';
import { hasBookingStarted } from '../bookingPanel/panelLogic';
import { to12h, formatCreatedAt, STATUS_STYLES } from './panelFormat';

// Moved verbatim out of BookingActionModal.jsx (CMD-216 split). `ctx` is the modal's scope.
const DetailsTab = ({ ctx }) => {
  const { actionError, aiConsultationOn, booking, checkInState, handleCheckIn, creator, customerReferral, dentists, editBlockMsg, editError, editForm, handleResolveReferralReward, handleStatusUpdate, inputClasses, isEditing, isLoading, isLocked, isMutationBlocked, isPanel, isSettled, isTerminal, isTreatmentStarted, navigate, nextStatuses, noShowGated, notes, onEditBooking, orgSlug, previewBooking, referredByOpen, rewardAmount, rewardError, rewardSubmitting, selectedTreatment, setActiveTab, setEditForm, setPendingStatus, setReferredByOpen, setRewardAmount, startEditing, treatments, userRole, variant, wideBody } = ctx;
  return (
              <div className={isPanel ? 'space-y-5' : 'space-y-4 sm:space-y-6'}>
                {/* Lock / Immutability Banner — payment-aware on Completed so it complements the Record Payment button */}
                {isMutationBlocked && (() => {
                  const banner = isLocked
                    ? { bg: 'bg-amber-50', border: 'border-amber-200', iconColor: 'text-amber-600', textColor: 'text-amber-700', icon: 'Lock', label: 'Day Closed — Locked' }
                    : booking.status === 'completed'
                      ? booking.paymentStatus === 'paid'
                        ? { bg: 'bg-success/5', border: 'border-success/20', iconColor: 'text-success', textColor: 'text-success', icon: 'ShieldCheck', label: 'Completed — Settled' }
                        : { bg: 'bg-warning/5', border: 'border-warning/20', iconColor: 'text-warning', textColor: 'text-warning', icon: 'Clock', label: 'Treatment Completed — Payment Pending' }
                      : isTerminal
                        ? { bg: 'bg-gray-50', border: 'border-gray-200', iconColor: 'text-gray-500', textColor: 'text-gray-600', icon: 'ShieldCheck', label: booking.status === 'cancelled' ? 'Cancelled — Immutable' : 'No Show — Immutable' }
                        : isSettled
                          ? { bg: 'bg-success/5', border: 'border-success/20', iconColor: 'text-success', textColor: 'text-success', icon: 'CheckCircle', label: 'Paid — Settled' }
                          : isTreatmentStarted
                            ? { bg: 'bg-gray-50', border: 'border-gray-200', iconColor: 'text-gray-500', textColor: 'text-gray-600', icon: 'Lock', label: 'Treatment Started — Locked (Discount/Payment still open)' }
                            : { bg: 'bg-gray-50', border: 'border-gray-200', iconColor: 'text-gray-500', textColor: 'text-gray-600', icon: 'Lock', label: 'Booking Locked' };
                  const tone = isPanel
                    ? { bg: 'bg-background', border: 'border-border', iconColor: 'text-text-tertiary', textColor: 'text-text-secondary' }
                    : banner;
                  return (
                    <div className={`flex items-center space-x-2 px-3 py-2.5 rounded-spa ${tone.bg} border ${tone.border}`}>
                      <Icon name={banner.icon} size={16} className={tone.iconColor} />
                      <span className={`font-body font-body-medium text-xs ${tone.textColor}`}>
                        {banner.label}
                      </span>
                    </div>
                  );
                })()}

                {/* Status and Actions - Stack on mobile (modal only: the panel shows status as the header pill and moves transitions to the footer) */}
                {!isPanel && (
                <div className="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-3">
                  <div className="flex items-center space-x-2">
                    <span className="font-body font-body-medium text-sm text-text-primary">Status:</span>
                    <span className={`inline-flex items-center px-2 py-1 rounded-sm text-xs font-caption font-caption-normal capitalize ${STATUS_STYLES[booking.status] || 'bg-gray-100 text-gray-500'}`}>
                      {booking.status.replace('-', ' ')}
                    </span>
                  </div>
                  {(aiConsultationOn && booking.status === 'in-progress' && canOpenConsultation(userRole) && orgSlug)
                    || (!isTerminal && !isLocked && nextStatuses.length > 0) ? (
                    <div className="flex flex-wrap gap-2">
                      {aiConsultationOn && booking.status === 'in-progress' && canOpenConsultation(userRole) && orgSlug && (
                        <Button
                          variant="primary"
                          size="sm"
                          iconName="Mic"
                          iconPosition="left"
                          className="min-h-[40px] sm:min-h-0 sm:h-auto"
                          onClick={() => navigate(`/${orgSlug}/bookings/${booking.bookingId}/consultation`)}
                        >
                          Start Consultation
                        </Button>
                      )}
                      {!isTerminal && !isLocked && nextStatuses.map((status) => {
                        const needsConfirm = status === 'cancelled' || status === 'no show';
                        const noShowGated = status === 'no show' && !hasBookingStarted(booking);
                        return (
                          <Button
                            key={status}
                            variant={needsConfirm ? 'outline-solid' : 'primary'}
                            size="sm"
                            className="min-h-[40px] sm:min-h-0 sm:h-auto"
                            onClick={() => needsConfirm ? setPendingStatus(status) : handleStatusUpdate(status)}
                            loading={isLoading}
                            disabled={noShowGated}
                            title={noShowGated ? "Available after the booking's scheduled time" : undefined}
                          >
                            {status === 'in-progress' ? 'Start' : status === 'no show' ? 'No Show' : status.charAt(0).toUpperCase() + status.slice(1)}
                          </Button>
                        );
                      })}
                    </div>
                  ) : null}
                </div>
                )}

                {isPanel && !isEditing && (() => {
                  // Alerts / previous due come from the calendar card's data (the panel's own fetch doesn't carry them).
                  const extras = previewBooking && (previewBooking.bookingId || previewBooking.id) === booking.bookingId ? previewBooking : null;
                  const dlist = (booking.dentists?.length > 0 ? booking.dentists : [booking.dentist]).filter(Boolean);
                  const mins = parseInt(booking.duration, 10) || 0;
                  const [sh, sm] = (booking.time || booking.startTime || '').slice(0, 5).split(':').map(Number);
                  const startM = Number.isFinite(sh) ? sh * 60 + (sm || 0) : null;
                  const fmt = (m) => `${(Math.floor(m / 60) % 12) || 12}:${String(m % 60).padStart(2, '0')}`;
                  const ap = (m) => (Math.floor(m / 60) % 24 >= 12 ? 'pm' : 'am');
                  let range = '';
                  if (startM !== null) {
                    const endM = startM + mins;
                    range = !mins ? `${fmt(startM)}${ap(startM)}`
                      : ap(startM) === ap(endM) ? `${fmt(startM)}–${fmt(endM)}${ap(endM)}`
                      : `${fmt(startM)}${ap(startM)}–${fmt(endM)}${ap(endM)}`;
                  }
                  const dObj = booking.date ? new Date(`${booking.date}T00:00:00`) : null;
                  const dateLabel = dObj && !Number.isNaN(dObj.getTime())
                    ? dObj.toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'short' }).replace(',', '')
                    : (booking.date || '');
                  const pay = booking.paymentStatus === 'paid' ? { label: 'Paid', cls: 'bg-success/10 text-success' }
                    : booking.paymentStatus === 'partial' ? { label: 'Partially paid', cls: 'bg-warning/10 text-warning' }
                    : { label: 'Unpaid', cls: 'bg-warning/10 text-warning' };
                  const npr = (n) => `NPR ${Number(n || 0).toLocaleString('en-IN')}`;
                  const phone = booking.customerPhone ? String(booking.customerPhone).replace(/^(\+?977)?[-\s]?(\d{10})$/, '+977 $2') : '';
                  const copy = (v) => { try { navigator.clipboard?.writeText(v); } catch (_) { /* clipboard unavailable */ } };
                  const copyBtn = (value, label) => (
                    <button type="button" onClick={() => copy(value)} aria-label={label} title={label}
                      className="opacity-0 group-hover:opacity-100 focus:opacity-100 p-1 rounded-spa text-text-tertiary hover:text-primary hover:bg-background spa-transition-fast">
                      <Icon name="Copy" size={12} />
                    </button>
                  );
                  const sectionHead = 'font-body font-medium text-xs uppercase tracking-wider text-text-tertiary whitespace-nowrap';
                  return (
                    <>
                      <div className="space-y-2" data-booking-summary>
                        <p className="font-body text-[15px] font-semibold text-text-primary">{dateLabel}{range ? ` · ${range}` : ''}</p>
                        <p className="font-body text-[13px] text-text-secondary">{booking.treatment}{mins ? ` · ${mins} min` : ''}</p>
                        {checkInState === 'arrived' && (
                          <p className="flex items-center gap-2 text-[13px] text-text-primary" data-arrived>
                            <Icon name="CheckCircle" size={14} className="text-success shrink-0" />
                            <span>Arrived at {new Date(booking.arrivedAt).toLocaleTimeString('en-US', { timeZone: 'Asia/Kathmandu', hour: 'numeric', minute: '2-digit' }).toLowerCase()}</span>
                            {handleCheckIn && !isLoading && <button type="button" onClick={() => handleCheckIn(true)} className="text-primary hover:underline">Undo</button>}
                          </p>
                        )}
                        {(dlist.length > 0 || booking.chairName) && (
                          <div className="flex items-center gap-2 text-[13px] text-text-primary min-w-0">
                            {dlist.length > 0 && (
                              <span className="flex -space-x-1.5 shrink-0">
                                {dlist.map((t) => (
                                  <span key={t.id} className="w-5 h-5 rounded-full bg-gray-100 text-gray-700 ring-2 ring-surface flex items-center justify-center text-[9px] font-medium">
                                    {String(t.name || '').split(/\s+/).filter((w) => w && !/^dr\.?$/i.test(w)).slice(0, 2).map((w) => w[0]).join('').toUpperCase()}
                                  </span>
                                ))}
                              </span>
                            )}
                            <span className="truncate">{dlist.map((t) => t.name).join(', ')}{booking.chairName ? `${dlist.length ? ' · ' : ''}${booking.chairName}` : ''}</span>
                          </div>
                        )}
                        <div className="flex items-center flex-wrap gap-x-2 gap-y-1">
                          <span className="font-body text-[13px] font-medium text-text-primary tabular-nums">{npr(booking.finalAmount ?? booking.baseAmount)}</span>
                          <span className={`px-2 py-0.5 rounded-full text-[11px] font-medium ${pay.cls}`}>{pay.label}</span>
                          {booking.paymentStatus !== 'paid' && (
                            <button type="button" onClick={() => setActiveTab('payment')} className="text-[13px] text-primary hover:underline">Collect payment →</button>
                          )}
                          {booking.discountAmount > 0 && <span className="text-xs text-text-tertiary tabular-nums">−{npr(booking.discountAmount)} discount</span>}
                          {extras?.previousDue?.amount > 0 && <span className="text-xs tabular-nums" style={{ color: '#7A5408' }}>· Prev. due {npr(extras.previousDue.amount)}</span>}
                        </div>
                      </div>

                      <AlertsBlock patientNotes={extras?.patientNotes} specialRequests={booking.specialRequests} />

                      <div className="border-t border-border pt-5 space-y-2">
                        <div className="flex items-center justify-between">
                          <h3 className={sectionHead}>Patient</h3>
                          {!isMutationBlocked && onEditBooking && (
                            <button onClick={startEditing} className="p-1.5 -mr-1.5 rounded-spa hover:bg-background spa-transition-fast text-text-secondary hover:text-primary" title="Edit booking details" aria-label="Edit booking details">
                              <Icon name="Pencil" size={14} />
                            </button>
                          )}
                        </div>
                        <div className="flex items-center gap-2">
                          <p className="font-body text-sm font-medium text-text-primary">{booking.customerName}</p>
                          {booking.isNewCustomer && <span className="px-1.5 py-0.5 rounded-full bg-primary/10 text-primary text-[10px] font-medium">New</span>}
                        </div>
                        {phone && (
                          <div className="group flex items-center gap-2 text-[13px] text-text-primary">
                            <Icon name="Phone" size={14} className="text-text-tertiary shrink-0" />
                            <a href={`tel:${String(booking.customerPhone).replace(/\s/g, '')}`} className="hover:underline tabular-nums">{phone}</a>
                            {copyBtn(phone, 'Copy phone')}
                          </div>
                        )}
                        {booking.customerEmail && (
                          <div className="group flex items-center gap-2 text-[13px] text-text-primary min-w-0">
                            <Icon name="Mail" size={14} className="text-text-tertiary shrink-0" />
                            <span className="break-all">{booking.customerEmail}</span>
                            {copyBtn(booking.customerEmail, 'Copy email')}
                          </div>
                        )}
                      </div>

                      {booking.referredBy && (
                        <div className="border-t border-border pt-5 space-y-2">
                          <h3 className={sectionHead}>Referral</h3>
                          <p className="text-[13px] text-text-primary"><span className="text-text-secondary">Referred by:</span> {booking.referredBy}</p>
                        </div>
                      )}
                    </>
                  );
                })()}

                {!(isPanel && !isEditing) && (
                <>
                {/* Customer & Treatment Information - Responsive grid */}
                <div className={isPanel ? `grid gap-6 ${wideBody ? 'grid-cols-2' : 'grid-cols-1'}` : 'grid grid-cols-1 sm:grid-cols-2 gap-4 sm:gap-6'}>
                  <div className="space-y-3 sm:space-y-4">
                    <div className="flex items-center justify-between">
                      <h3 className={isPanel ? 'font-body font-medium text-xs uppercase tracking-wider text-text-tertiary whitespace-nowrap' : 'font-heading font-heading-medium text-sm sm:text-base text-text-primary'}>
                        {isPanel ? 'Customer' : 'Customer Information'}
                      </h3>
                      {!isMutationBlocked && !isEditing && onEditBooking && (
                        <button
                          onClick={startEditing}
                          className="p-1.5 rounded-spa hover:bg-background spa-transition-fast text-text-secondary hover:text-primary"
                          title="Edit booking details"
                        >
                          <Icon name="Pencil" size={14} />
                        </button>
                      )}
                    </div>
                    <div className="space-y-2.5 sm:space-y-3">
                      <div>
                        <label className="font-body font-body-medium text-xs sm:text-sm text-text-secondary">Name</label>
                        {isEditing ? (
                          <input
                            type="text"
                            value={editForm.customerName}
                            onChange={(e) => setEditForm(f => ({ ...f, customerName: e.target.value }))}
                            className={inputClasses}
                          />
                        ) : (
                          <p className="font-body font-body-normal text-sm text-text-primary">{booking.customerName}</p>
                        )}
                      </div>
                      {(booking.customerEmail && !isEditing) && (
                        <div>
                          <label className="font-body font-body-medium text-xs sm:text-sm text-text-secondary">Email</label>
                          <p className="font-body font-body-normal text-sm text-text-primary break-all">{booking.customerEmail}</p>
                        </div>
                      )}
                      <div>
                        <label className="font-body font-body-medium text-xs sm:text-sm text-text-secondary">Phone</label>
                        {isEditing ? (
                          <input
                            type="tel"
                            value={editForm.customerPhone}
                            onChange={(e) => setEditForm(f => ({ ...f, customerPhone: e.target.value }))}
                            className={inputClasses}
                            placeholder="Phone number"
                          />
                        ) : (
                          booking.customerPhone ? (
                            <p className="font-body font-body-normal text-sm text-text-primary">{booking.customerPhone}</p>
                          ) : (
                            <p className="font-body font-body-normal text-sm text-text-secondary italic">Not provided</p>
                          )
                        )}
                      </div>
                    </div>
                  </div>

                  <div className="space-y-3 sm:space-y-4">
                    <h3 className={isPanel ? 'font-body font-medium text-xs uppercase tracking-wider text-text-tertiary whitespace-nowrap' : 'font-heading font-heading-medium text-sm sm:text-base text-text-primary'}>
                      {isPanel ? 'Treatment' : 'Treatment Details'}
                    </h3>
                    <div className="space-y-2.5 sm:space-y-3">
                      <div>
                        <label className="font-body font-body-medium text-xs sm:text-sm text-text-secondary">Treatment</label>
                        {isEditing && treatments?.length > 0 ? (
                          <>
                            <CustomSelect
                              value={editForm.treatmentId}
                              onChange={(val) => setEditForm(f => ({ ...f, treatmentId: val }))}
                              options={treatments.map(s => ({ value: s.id, label: s.name }))}
                              placeholder="Select treatment"
                              searchable
                              size="sm"
                            />
                            {selectedTreatment && (
                              <p className="font-caption text-xs text-text-secondary mt-1">
                                {selectedTreatment.duration_minutes} min — NPR {selectedTreatment.price_npr?.toLocaleString('en-IN')}
                              </p>
                            )}
                          </>
                        ) : (
                          <p className="font-body font-body-normal text-sm text-text-primary">{booking.treatment}</p>
                        )}
                      </div>
                      {!isEditing && (
                        <div className="flex gap-4">
                          <div>
                            <label className="font-body font-body-medium text-xs sm:text-sm text-text-secondary">Duration</label>
                            <p className="font-body font-body-normal text-sm text-text-primary">{booking.duration}</p>
                          </div>
                          <div>
                            <label className="font-body font-body-medium text-xs sm:text-sm text-text-secondary">Price</label>
                            <p className="font-body font-body-normal text-sm text-text-primary">{booking.price}</p>
                          </div>
                        </div>
                      )}
                      <div>
                        <label className="font-body font-body-medium text-xs sm:text-sm text-text-secondary">Date & Time</label>
                        {isEditing ? (
                          <div className="flex gap-2">
                            <input
                              type="date"
                              value={editForm.date}
                              onChange={(e) => setEditForm(f => ({ ...f, date: e.target.value }))}
                              className={inputClasses}
                            />
                            <input
                              type="time"
                              value={editForm.startTime}
                              onChange={(e) => setEditForm(f => ({ ...f, startTime: e.target.value }))}
                              className={inputClasses}
                            />
                          </div>
                        ) : null}
                        {isEditing ? (
                          <BlockOverlapWarning message={editBlockMsg} className="mt-2" />
                        ) : (
                          <p className="font-body font-body-normal text-sm text-text-primary">{booking.date} at {to12h(booking.time || booking.startTime)}</p>
                        )}
                      </div>
                      <div>
                        <label className="font-body font-body-medium text-xs sm:text-sm text-text-secondary">Payment</label>
                        <p className={`font-body font-body-medium text-sm ${booking.paymentStatus === 'paid' ? 'text-success' : 'text-warning'}`}>
                          {booking.paymentStatus === 'paid' ? 'Paid' : booking.paymentStatus === 'partial' ? 'Partial' : 'Unpaid'}
                        </p>
                      </div>
                    </div>
                  </div>
                </div>

                {/* Dentist(s) */}
                {(booking.dentists?.length > 0 || booking.dentist) && !isEditing && (
                  <div className="space-y-1.5 sm:space-y-2">
                    <label className="inline-block font-body font-body-medium text-xs sm:text-sm text-text-secondary">
                      Assigned Dentist{(booking.dentists?.length || 0) > 1 ? 's' : ''}
                    </label>
                    <div className="font-body font-body-normal text-sm text-text-primary">
                      {(booking.dentists?.length > 0 ? booking.dentists : [booking.dentist]).filter(Boolean).map((t, i) => (
                        <span key={t.id}>
                          {i > 0 && ', '}
                          {t.name}{t.gender ? ` (${t.gender})` : ''}
                        </span>
                      ))}
                    </div>
                  </div>
                )}

                {/* Special Requests */}
                <div className="space-y-1.5 sm:space-y-2">
                  <label className="inline-block font-body font-body-medium text-xs sm:text-sm text-text-secondary">Special Requests</label>
                  {isEditing ? (
                    <textarea
                      value={editForm.specialRequests}
                      onChange={(e) => setEditForm(f => ({ ...f, specialRequests: e.target.value }))}
                      rows={2}
                      placeholder="Any special requests or notes..."
                      className={`${inputClasses} resize-none`}
                    />
                  ) : booking.specialRequests ? (
                    <div className="p-2.5 sm:p-3 bg-background rounded-spa">
                      <p className="font-body font-body-normal text-sm text-text-primary">{booking.specialRequests}</p>
                    </div>
                  ) : (
                    <p className="font-body font-body-normal text-sm text-text-secondary italic">None</p>
                  )}
                </div>

                {/* Referred by — type freely or pick an existing dentist */}
                <div className="space-y-1.5 sm:space-y-2">
                  <label className="inline-block font-body font-body-medium text-xs sm:text-sm text-text-secondary">Referred by</label>
                  {isEditing ? (
                    <div className="relative">
                      <input
                        type="text"
                        value={editForm.referredBy || ''}
                        onChange={(e) => { setEditForm(f => ({ ...f, referredBy: e.target.value })); setReferredByOpen(true); }}
                        onFocus={() => setReferredByOpen(true)}
                        onBlur={() => setTimeout(() => setReferredByOpen(false), 150)}
                        placeholder="Type a name or pick a dentist…"
                        className={inputClasses}
                      />
                      {referredByOpen && (() => {
                        const q = (editForm.referredBy || '').toLowerCase().trim();
                        const matches = dentists.filter(t => !q || t.name.toLowerCase().includes(q));
                        if (matches.length === 0) return null;
                        return (
                          <div className="absolute z-dropdown mt-1 w-full bg-surface border border-border rounded-spa shadow-spa-elevated max-h-[180px] overflow-y-auto">
                            {matches.map(t => (
                              <button
                                key={t.id}
                                type="button"
                                onMouseDown={() => { setEditForm(f => ({ ...f, referredBy: t.name })); setReferredByOpen(false); }}
                                className="w-full text-left px-3 py-2 text-sm text-text-primary hover:bg-background spa-transition-fast"
                              >
                                {t.name}
                              </button>
                            ))}
                          </div>
                        );
                      })()}
                    </div>
                  ) : booking.referredBy ? (
                    <div className="p-2.5 sm:p-3 bg-background rounded-spa">
                      <p className="font-body font-body-normal text-sm text-text-primary">{booking.referredBy}</p>
                    </div>
                  ) : (
                    <p className="font-body font-body-normal text-sm text-text-secondary italic">None</p>
                  )}
                </div>
                </>
                )}

                {/* Customer-to-customer referral reward — separate from the legacy
                    staff/dentist referredBy field above. Only present when this
                    booking was the referred customer's first booking. */}
                {customerReferral && (
                  <div className="space-y-1.5 sm:space-y-2">
                    <label className="inline-block font-body font-body-medium text-xs sm:text-sm text-text-secondary">Referred by (customer)</label>
                    <div className="p-2.5 sm:p-3 bg-background rounded-spa flex items-center justify-between gap-2">
                      <div className="min-w-0">
                        <p className="font-body font-body-normal text-sm text-text-primary truncate">
                          {customerReferral.referrerName}
                          {customerReferral.referrerPhone ? ` · ${customerReferral.referrerPhone}` : ''}
                        </p>
                        <p className="font-caption text-xs text-text-tertiary">
                          {customerReferral.rewardType === 'voucher'
                            ? (customerReferral.rewardLabel || 'Gift Voucher')
                            : 'Wallet credit'}
                          {customerReferral.rewardAmount > 0 ? ` — NPR ${customerReferral.rewardAmount.toLocaleString('en-IN')}` : ''}
                        </p>
                      </div>
                      <span className={`shrink-0 px-2 py-0.5 rounded-full text-[11px] font-caption font-caption-medium ${
                        customerReferral.rewardStatus === 'credited' ? 'bg-success/10 text-success' : 'bg-amber-100 text-amber-800'
                      }`}>
                        {customerReferral.rewardStatus === 'credited' ? 'Credited' : 'Pending'}
                      </span>
                    </div>

                    {customerReferral.rewardStatus === 'pending' && customerReferral.requiresManualReward && ['manager', 'admin'].includes(userRole) && (
                      <div className="p-2.5 sm:p-3 bg-background rounded-spa space-y-2">
                        <p className="font-body font-body-medium text-xs sm:text-sm text-text-primary">Wallet credit amount</p>
                        <input
                          type="number"
                          min="0"
                          value={rewardAmount}
                          onWheel={(e) => e.target.blur()}
                          onChange={(e) => setRewardAmount(e.target.value)}
                          placeholder="e.g. 500 (leave blank for the org default)"
                          className="w-full h-10 px-3 rounded-md border border-gray-200 bg-white text-sm text-gray-900 placeholder:text-gray-400 focus:outline-hidden focus:ring-1 focus:ring-primary focus:border-primary"
                        />
                        {rewardError && (
                          <p className="font-caption text-xs text-error">{rewardError}</p>
                        )}
                        <Button
                          type="button"
                          size="sm"
                          onClick={handleResolveReferralReward}
                          loading={rewardSubmitting}
                          disabled={rewardSubmitting}
                        >
                          Issue Reward
                        </Button>
                      </div>
                    )}
                  </div>
                )}

                {/* Created-by audit line — only when a staff creator was recorded */}
                {!isPanel && !isEditing && creator?.createdByName && (
                  <div className="pt-3 border-t border-border">
                    <p className="font-caption text-xs text-text-tertiary">
                      <Icon name="UserPlus" size={12} className="inline-block mr-1 -mt-0.5" />
                      Created by{' '}
                      <span className="text-text-secondary">{creator.createdByName}</span>
                      {creator.createdAt ? ` · ${formatCreatedAt(creator.createdAt)}` : ''}
                    </p>
                  </div>
                )}

                {/* Panel meta line: booking number + created-by audit */}
                {isPanel && !isEditing && (
                  <div className="border-t border-border pt-4 group flex items-center flex-wrap gap-x-1 text-xs text-text-tertiary">
                    <span className="tabular-nums">{booking.id}</span>
                    {booking.id && (
                      <button type="button" onClick={() => { try { navigator.clipboard?.writeText(String(booking.id)); } catch (_) { /* clipboard unavailable */ } }}
                        aria-label="Copy booking number" title="Copy booking number"
                        className="opacity-0 group-hover:opacity-100 focus:opacity-100 p-1 rounded-spa hover:text-primary hover:bg-background spa-transition-fast">
                        <Icon name="Copy" size={12} />
                      </button>
                    )}
                    {creator?.createdByName && <span>· Created by {creator.createdByName}{creator.createdAt ? ` · ${formatCreatedAt(creator.createdAt)}` : ''}</span>}
                  </div>
                )}

                {/* Action error (status update failures) */}
                {actionError && !editError && (
                  <div className="flex items-center space-x-2 px-3 py-2.5 rounded-spa bg-error/10 border border-error/20">
                    <Icon name="AlertTriangle" size={14} className="text-error shrink-0" />
                    <span className="font-body font-body-normal text-xs text-error">{actionError}</span>
                  </div>
                )}

                {/* Edit error */}
                {editError && (
                  <div className="flex items-center space-x-2 px-3 py-2.5 rounded-spa bg-error/10 border border-error/20">
                    <Icon name="AlertTriangle" size={14} className="text-error shrink-0" />
                    <span className="font-body font-body-normal text-xs text-error">{editError}</span>
                  </div>
                )}
              </div>
  );
};

export default DetailsTab;
